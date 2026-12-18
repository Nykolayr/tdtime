import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tdtime/common/camera_scan_diagnostics.dart';
import 'package:tdtime/common/ftp_diagnostics_reporter.dart';
import 'package:tdtime/common/last_scan_log.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/alerts.dart';
import 'package:tdtime/presentation/widgets/app_bar.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';

/// Сканирование QR торговой точки: только QR, устойчивое чтение.
const List<BarcodeFormat> kTtQrScanFormats = [BarcodeFormat.qrCode];

const int kTtQrStableReadCount = 3;

/// Задержка перед start() на iOS — снижает чёрный/белый экран при повторном открытии.
const Duration kIosCameraStartDelay = Duration(milliseconds: 350);

bool get _isIos => !kIsWeb && Platform.isIOS;

Barcode? pickPreferredBarcode(List<Barcode> barcodes) {
  for (final barcode in barcodes) {
    if (barcode.format == BarcodeFormat.qrCode &&
        barcode.rawValue != null &&
        barcode.rawValue!.trim().isNotEmpty) {
      return barcode;
    }
  }
  for (final barcode in barcodes) {
    if (barcode.rawValue != null && barcode.rawValue!.trim().isNotEmpty) {
      return barcode;
    }
  }
  return null;
}

MobileScannerController createScanController({
  required List<BarcodeFormat> formats,
  required bool requireStableRead,
}) {
  return MobileScannerController(
    autoStart: !_isIos,
    formats: formats,
    facing: CameraFacing.back,
    // Разовый скан (DM/PDF417) — каждый кадр: на слабых камерах иначе
    // часть кодов просто не доходит до детектора. QR ТТ — normal+stable.
    detectionSpeed: requireStableRead
        ? DetectionSpeed.normal
        : DetectionSpeed.unrestricted,
    detectionTimeoutMs: requireStableRead ? 500 : 800,
  );
}

class ScanScreen extends StatelessWidget {
  final Function(Barcode) onScan;
  final List<BarcodeFormat>? formats;
  final bool requireStableRead;
  final int stableReadCount;
  final String? title;
  final ScanKind scanKind;
  final String? ttId;

  const ScanScreen({
    super.key,
    required this.onScan,
    this.formats,
    this.requireStableRead = false,
    this.stableReadCount = kTtQrStableReadCount,
    this.title,
    this.scanKind = ScanKind.dataMatrix,
    this.ttId,
  });

  @override
  Widget build(BuildContext context) {
    return _ScanCameraScreen(
      title: title ?? 'Сканирование кода',
      formats:
          formats ?? const [BarcodeFormat.qrCode, BarcodeFormat.dataMatrix],
      requireStableRead: requireStableRead,
      stableReadCount: stableReadCount,
      hint: requireStableRead
          ? 'Держите QR торговой точки в рамке'
          : 'Поднесите код к прозрачному окну',
      onScan: onScan,
      scanKind: scanKind,
      ttId: ttId,
    );
  }
}

class QrScanPage extends StatelessWidget {
  const QrScanPage({super.key});

  @override
  Widget build(BuildContext context) {
    return _ScanCameraScreen(
      title: 'Сканирование QR торговой точки',
      formats: kTtQrScanFormats,
      requireStableRead: true,
      stableReadCount: kTtQrStableReadCount,
      hint: 'Держите QR торговой точки в рамке',
      onScan: (_) {},
      popWithGoRouter: true,
      scanKind: ScanKind.ttQr,
    );
  }
}

class _ScanCameraScreen extends StatefulWidget {
  final String title;
  final List<BarcodeFormat> formats;
  final bool requireStableRead;
  final int stableReadCount;
  final String hint;
  final Function(Barcode) onScan;
  final bool popWithGoRouter;
  final ScanKind scanKind;
  final String? ttId;

  const _ScanCameraScreen({
    required this.title,
    required this.formats,
    required this.requireStableRead,
    required this.stableReadCount,
    required this.hint,
    required this.onScan,
    this.popWithGoRouter = false,
    this.scanKind = ScanKind.dataMatrix,
    this.ttId,
  });

  @override
  State<_ScanCameraScreen> createState() => _ScanCameraScreenState();
}

class _ScanCameraScreenState extends State<_ScanCameraScreen>
    with WidgetsBindingObserver {
  late final MobileScannerController _controller;
  late final DateTime _openedAt;
  Timer? _snapshotTimer;
  Timer? _watchdogTimer;
  String _cameraSnapshotOpen = '—';
  String _cameraSnapshot2s = '—';
  bool _isTorchOn = false;
  bool _accepted = false;
  bool _cameraReleased = false;
  bool _diagnosticsShown = false;
  bool _isClosing = false;
  bool _logSaved = false;
  bool _cameraFailed = false;
  bool _stoppedByLifecycle = false;
  int _watchdogAttempts = 0;
  String? _lastReportedErrorKey;
  String? _lastStableValue;
  int _stableCount = 0;

  @override
  void initState() {
    super.initState();
    _openedAt = DateTime.now();
    _controller = createScanController(
      formats: widget.formats,
      requireStableRead: widget.requireStableRead,
    );
    _controller.addListener(_onCameraStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _cameraSnapshotOpen = LastScanLog.snapshotCamera(_controller, 'открытие');
      _reportScan('scan_open');
    });
    _snapshotTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      _cameraSnapshot2s = LastScanLog.snapshotCamera(_controller, '+2 сек');
      _reportScan('scan_state_2s');
    });
    WidgetsBinding.instance.addObserver(this);
    // Вотчдог белого экрана: камера должна подняться за первые секунды.
    _watchdogTimer = Timer(const Duration(milliseconds: 2500), _watchdogCheck);
    if (_isIos) {
      _scheduleIosCameraStart();
    }
  }

  // ─── Единый владелец камеры ───
  // Все start/stop/restart идут через одну цепочку: параллельных операций
  // не существует, поэтому гонка «already running/initializing» невозможна.
  // useAppLifecycleState у виджета выключен — плагин камерой не управляет.
  Future<void> _camChain = Future.value();

  Future<void> _camOp(Future<void> Function() action) {
    final prev = _camChain;
    final completer = Completer<void>();
    _camChain = completer.future;
    return prev.then((_) async {
      try {
        await action();
      } catch (e) {
        Logger.e('camera op error: $e');
      } finally {
        completer.complete();
      }
    });
  }

  /// Старт, только если камера не запущена и не запускается.
  Future<void> _camStart() {
    return _camOp(() async {
      if (_cameraReleased || !mounted) return;
      final v = _controller.value;
      if (v.isRunning || v.isStarting) return;
      await _controller.start();
    });
  }

  /// Стоп, если камера жива. Флаг release не проверяем — стоп нужен всегда.
  Future<void> _camStop() {
    return _camOp(() async {
      final v = _controller.value;
      if (!v.isRunning && !v.isStarting) return;
      try {
        await _controller.stop();
      } catch (_) {}
    });
  }

  /// Полный рестарт в одной сериализованной операции.
  /// Успешный start снимает и липкую ошибку (copyWith не сохраняет error).
  Future<void> _camRestart() {
    return _camOp(() async {
      if (_cameraReleased || !mounted) return;
      try {
        await _controller.stop();
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (_cameraReleased || !mounted) return;
      try {
        await _controller.start();
      } on MobileScannerException catch (e) {
        // «already running/initializing» — платформа не отпустила сессию:
        // ещё один жёсткий stop и финальная попытка в этой же операции.
        Logger.e('restart start error: ${e.errorCode.name}');
        try {
          await _controller.stop();
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (_cameraReleased || !mounted) return;
        await _controller.start();
      }
    });
  }

  /// Свой lifecycle вместо useAppLifecycleState плагина — через тот же
  /// мьютекс. На inactive (шторка/баннер iOS) НЕ реагируем: это главный
  /// источник churn'а start/stop и гонок на iOS.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_cameraReleased || !mounted) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _stoppedByLifecycle = true;
      unawaited(_camStop());
    } else if (state == AppLifecycleState.resumed && _stoppedByLifecycle) {
      _stoppedByLifecycle = false;
      unawaited(_camStart());
    }
  }

  /// Компактный снимок состояния камеры для серверной телеметрии.
  Map<String, dynamic> _camState() {
    final s = _controller.value;
    final err = s.error;
    return {
      'scanKind': widget.scanKind.name,
      'ttId': widget.ttId,
      'camInit': s.isInitialized,
      'camRunning': s.isRunning,
      'camStarting': s.isStarting,
      'camPermission': s.hasCameraPermission,
      'camError': err?.errorCode.name,
      'camErrorMsg': err?.errorDetails?.message,
      'camPreview': '${s.size.width.toInt()}x${s.size.height.toInt()}',
    };
  }

  /// Скан-события на серверный debug-эндпоинт (тот же канал, что FTP).
  void _reportScan(
    String operation, {
    String? message,
    bool ok = false,
    Map<String, dynamic>? extra,
  }) {
    FtpDiagnosticsReporter.report(
      stage: 'scan',
      host: '-',
      login: '-',
      operation: operation,
      message: message,
      ok: ok,
      extra: {..._camState(), ...?extra},
    );
  }

  void _watchdogCheck() {
    if (!mounted || _cameraReleased || _accepted || _isClosing) return;
    final s = _controller.value;
    if (s.isRunning && s.error == null) return; // всё хорошо
    if (s.isStarting) {
      // ещё стартует (бывает долго на нагруженных iOS) — перепроверим
      _watchdogTimer = Timer(const Duration(seconds: 3), _watchdogCheck);
      return;
    }
    final errCode = s.error?.errorCode.name ?? 'none';
    // Отказ в разрешении рестартом не лечится — честный экран сразу.
    if (s.error?.errorCode == MobileScannerErrorCode.permissionDenied) {
      if (!_cameraFailed) {
        setState(() => _cameraFailed = true);
        _reportScan('scan_watchdog', message: 'нет разрешения камеры');
      }
      return;
    }
    if (_watchdogAttempts >= 3) {
      if (!_cameraFailed) {
        setState(() => _cameraFailed = true);
        _reportScan(
          'scan_watchdog',
          message:
              'не поднялась после $_watchdogAttempts рестартов, err=$errCode',
        );
      }
      return;
    }
    _watchdogAttempts++;
    // Любое нездоровое состояние (белый экран, липкая ошибка, зависший
    // старт) лечим рестартом — ошибка снимается успешным start().
    _reportScan(
      'scan_watchdog',
      message:
          'рестарт #$_watchdogAttempts: running=${s.isRunning} '
          'starting=${s.isStarting} err=$errCode',
    );
    unawaited(_scheduleRecheckAfter(_camRestart()));
  }

  Future<void> _scheduleRecheckAfter(Future<void> op) async {
    await op;
    if (!mounted) return;
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer(const Duration(seconds: 3), _watchdogCheck);
  }

  void _onManualRetry() {
    _watchdogAttempts = 0;
    setState(() => _cameraFailed = false);
    _reportScan('scan_watchdog', message: 'ручной рестарт');
    unawaited(_scheduleRecheckAfter(_camRestart()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _snapshotTimer?.cancel();
    _watchdogTimer?.cancel();
    _controller.removeListener(_onCameraStateChanged);
    if (!_logSaved) {
      unawaited(_saveScanLog(result: ScanLogResult.cancelled));
    }
    // Старты блокируются флагом; финальный стоп встаёт в цепочку
    // после всех незавершённых операций — камера гарантированно отпущена.
    _cameraReleased = true;
    unawaited(
      _camOp(() async {
        try {
          await _controller.stop();
        } catch (_) {}
      }),
    );
    _controller.dispose();
    super.dispose();
  }

  /// iOS: start после анимации перехода + пауза, чтобы предыдущая сессия успела stop().
  void _scheduleIosCameraStart() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _cameraReleased) return;

      Future<void> startDelayed() async {
        await Future<void>.delayed(kIosCameraStartDelay);
        if (!mounted || _cameraReleased) return;
        await _camStart();
      }

      final animation = ModalRoute.of(context)?.animation;
      if (animation == null || animation.status == AnimationStatus.completed) {
        unawaited(startDelayed());
        return;
      }

      void handler(AnimationStatus status) {
        if (status == AnimationStatus.completed) {
          animation.removeStatusListener(handler);
          unawaited(startDelayed());
        }
      }

      animation.addStatusListener(handler);
    });
  }

  void _onCameraStateChanged() {
    final error = _controller.value.error;
    if (error != null) {
      final key =
          '${error.errorCode.name}|${error.errorDetails?.message ?? ''}';
      if (_lastReportedErrorKey != key) {
        _lastReportedErrorKey = key;
        _reportScan(
          'scan_error',
          message:
              '${error.errorCode.name}: ${error.errorDetails?.message ?? ''}',
        );
      }
      // Диалог с диагностикой — только для невосстановимого (разрешение).
      // Остальные ошибки (already running, initializing, зависший старт)
      // лечит вотчдог рестартом — агента диалогом не дёргаем.
      if (error.errorCode == MobileScannerErrorCode.permissionDenied) {
        unawaited(_showDiagnosticsOnError());
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveScanLog({
    required ScanLogResult result,
    Barcode? barcode,
  }) async {
    if (_logSaved) return;
    _logSaved = true;
    final error = _controller.value.error;
    await LastScanLog.recordScan(
      scanKind: widget.scanKind,
      openedAt: _openedAt,
      closedAt: DateTime.now(),
      result: result,
      controller: _controller,
      formats: widget.formats,
      screenTitle: widget.title,
      ttId: widget.ttId,
      scannedCode: barcode?.rawValue,
      barcodeFormat: barcode?.format.name,
      errorMessage: error?.errorDetails?.message ?? error?.errorCode.message,
      cameraSnapshotOpen: _cameraSnapshotOpen,
      cameraSnapshot2s: _cameraSnapshot2s,
      cameraSnapshotClose: LastScanLog.snapshotCamera(_controller, 'закрытие'),
    );
    _reportScan(
      'scan_close',
      message:
          '${result.label}, ${DateTime.now().difference(_openedAt).inSeconds}с, '
          'код=${barcode != null ? 'да' : 'нет'}',
      ok: result == ScanLogResult.success,
    );
  }

  Future<void> _closeScreen([Object? result]) async {
    if (_isClosing) return;
    _isClosing = true;
    if (!_logSaved) {
      if (result is Barcode) {
        await _saveScanLog(result: ScanLogResult.success, barcode: result);
      } else if (_controller.value.error != null) {
        await _saveScanLog(result: ScanLogResult.error);
      } else {
        await _saveScanLog(result: ScanLogResult.cancelled);
      }
    }
    // Флаг до стопа: вотчдог/lifecycle не успеют поставить старт
    // в цепочку, пока экран закрывается.
    _cameraReleased = true;
    await _camStop();
    if (!mounted) return;
    if (widget.popWithGoRouter) {
      context.pop(result);
    } else {
      Navigator.pop(context, result);
    }
  }

  Future<void> _showDiagnosticsOnError() async {
    final error = _controller.value.error;
    if (error == null || _diagnosticsShown || !mounted || _isClosing) {
      return;
    }
    _diagnosticsShown = true;

    final diagnostics = await collectCameraScanDiagnostics(
      controller: _controller,
      screenTitle: widget.title,
      formats: widget.formats,
    );

    if (!mounted || _isClosing) return;

    await showAppContentAlert(
      context,
      title: 'Ошибка камеры',
      dark: true,
      content: SingleChildScrollView(
        child: SelectableText(
          diagnostics.toDisplayText(),
          style: AppText.text12.copyWith(
            color: AppColor.white,
            fontFamily: 'monospace',
          ),
        ),
      ),
      actions: [
        ButtonDialogAction(
          text: 'Закрыть',
          iconPath: 'assets/svg/exit.svg',
          onDarkBackground: true,
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );
  }

  Future<void> _handleDetect(Barcode barcode) async {
    if (_accepted || _isClosing) return;

    final raw = barcode.rawValue?.trim();
    if (raw == null || raw.isEmpty) return;

    if (widget.requireStableRead) {
      if (raw == _lastStableValue) {
        _stableCount++;
      } else {
        _lastStableValue = raw;
        _stableCount = 1;
      }
      if (_stableCount < widget.stableReadCount) return;
    }

    _accepted = true;
    widget.onScan(barcode);
    await _closeScreen(barcode);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _closeScreen(result);
      },
      child: Scaffold(
        appBar: AppBars(
          title: widget.title,
          isBack: true,
          onBackPressed: () => unawaited(_closeScreen()),
        ),
        body: Stack(
          children: [
            MobileScanner(
              controller: _controller,
              // Владелец камеры — только этот экран (сериализованные операции).
              // Авто-start/stop плагина по lifecycle создавал гонку
              // «already running» и churn AVCaptureSession на iOS.
              useAppLifecycleState: false,
              tapToFocus: true,
              errorBuilder: (context, error) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  unawaited(_showDiagnosticsOnError());
                });
                return ColoredBox(
                  color: Colors.black,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        error.errorCode.message,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                );
              },
              onDetect: (capture) async {
                final barcode = pickPreferredBarcode(capture.barcodes);
                if (barcode != null) {
                  await _handleDetect(barcode);
                }
              },
            ),
            const QRScannerOverlay(),
            if (_cameraFailed)
              Positioned.fill(
                child: ColoredBox(
                  color: const Color(0xEE1A1F2E),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.videocam_off_outlined,
                            color: Colors.white,
                            size: 48,
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Камера не запустилась',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Попробуйте обновить. Если не помогло —\n'
                            'проверьте разрешение камеры в настройках '
                            'телефона и что камера не занята '
                            'другим приложением.',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 20),
                          ElevatedButton.icon(
                            onPressed: _onManualRetry,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Обновить'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColor.blue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 28,
                                vertical: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              bottom: 130,
              left: 0,
              right: 0,
              child: Center(
                child: Text(
                  widget.hint,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w500,
                    shadows: [Shadow(blurRadius: 8, color: Colors.black)],
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            Positioned(
              bottom: 50,
              left: 0,
              right: 0,
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: Icon(
                        _isTorchOn ? Icons.flash_on : Icons.flash_off,
                        color: _isTorchOn ? Colors.yellow : Colors.white,
                        size: 40,
                      ),
                      tooltip: 'Включить/выключить фонарик',
                      onPressed: _cameraReleased
                          ? null
                          : () async {
                              await _controller.toggleTorch();
                              if (mounted) {
                                setState(() => _isTorchOn = !_isTorchOn);
                              }
                            },
                    ),
                    const SizedBox(width: 24),
                    IconButton(
                      icon: const Icon(
                        Icons.refresh,
                        color: Colors.white,
                        size: 36,
                      ),
                      tooltip: 'Перезапустить камеру',
                      onPressed: _cameraReleased ? null : _onManualRetry,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class QRScannerOverlay extends StatelessWidget {
  const QRScannerOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return const Positioned.fill(
      child: CustomPaint(painter: QRScannerOverlayPainter()),
    );
  }
}

class QRScannerOverlayPainter extends CustomPainter {
  const QRScannerOverlayPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const double windowWidth = 280;
    const double windowHeight = 280;
    const double cornerRadius = 22;
    const double strokeWidth = 4;

    final Rect scanRect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2 - 20),
      width: windowWidth,
      height: windowHeight,
    );

    final Path overlay = Path()..addRect(Offset.zero & size);
    final Path hole = Path()
      ..addRRect(
        RRect.fromRectAndRadius(scanRect, const Radius.circular(cornerRadius)),
      );
    final Path mask = Path.combine(PathOperation.difference, overlay, hole);

    final Paint dimPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.6)
      ..style = PaintingStyle.fill;
    canvas.drawPath(mask, dimPaint);

    final Paint framePaint = Paint()
      ..color = Colors.white
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    canvas.drawRRect(
      RRect.fromRectAndRadius(scanRect, const Radius.circular(cornerRadius)),
      framePaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
