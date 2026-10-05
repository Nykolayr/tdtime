import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:flutter_svg/svg.dart';
import 'package:gap/gap.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:tdtime/common/last_scan_log.dart';
import 'package:tdtime/domain/models/port_matrix_device.dart';
import 'package:tdtime/domain/repository/port_matrix_repository.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tdtime/domain/repository/user_repository.dart';
import 'package:tdtime/presentation/screens/main/bloc/main_bloc.dart';
import 'package:tdtime/presentation/screens/main/widget.dart';
import 'package:tdtime/presentation/screens/scan/qr_code_scan.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/alerts.dart';
import 'package:tdtime/presentation/widgets/app_bar.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';
import 'package:tdtime/presentation/widgets/port_matrix_device_sheet.dart';
import 'package:tdtime/presentation/widgets/text_field2.dart';

class DataMatrixScanPage extends StatefulWidget {
  const DataMatrixScanPage({super.key});
  @override
  State<DataMatrixScanPage> createState() => DataMatrixScanPageState();
}

class DataMatrixScanPageState extends State<DataMatrixScanPage> {
  final GlobalKey qrKey = GlobalKey(debugLabel: 'QR');
  MainBloc bloc = Get.find<MainBloc>();
  MobileScannerController? controller;
  bool _isClosingSession = false;
  bool _isConnectingPortMatrix = false;
  bool _isPortMatrixConnected = false;
  String error = '';
  String _portMatrixStatus = 'Не подключен';
  bool isLoading = false;
  /// Результат последнего скана с камеры (null, если закрыли экран без скана).
  Barcode? _cameraScanResult;
  final PortMatrixRepository _portMatrixRepository =
      Get.find<PortMatrixRepository>();
  StreamSubscription<String>? _portScanSubscription;
  StreamSubscription<bool>? _portConnectionSubscription;
  @override
  void initState() {
    super.initState();
    _portMatrixStatus = _portMatrixRepository.defaultDevice == null
        ? 'Устройство не выбрано'
        : 'Устройство выбрано: ${_portMatrixRepository.defaultDevice!.name}';
    _isPortMatrixConnected = _portMatrixRepository.isConnected;
    _portConnectionSubscription =
        _portMatrixRepository.connectionStream.listen((connected) {
      if (!mounted) return;
      setState(() {
        _isPortMatrixConnected = connected;
        if (connected) {
          final name =
              _portMatrixRepository.defaultDevice?.name ?? 'Port Matrix';
          _portMatrixStatus = 'Подключен: $name';
        } else if (_portMatrixRepository.defaultDevice != null) {
          _portMatrixStatus =
              'Отключен: ${_portMatrixRepository.defaultDevice!.name}';
        } else {
          _portMatrixStatus = 'Не подключен';
        }
      });
    });
    _portScanSubscription = _portMatrixRepository.scanCodeStream.listen((code) {
      final parsed = code.trim();
      if (parsed.isEmpty) return;
      bloc.add(AddMatrixEvent(id: parsed));
      _showPortScanToast(parsed);
    });
    _tryAutoConnectPortMatrix();
  }

  @override
  void dispose() {
    _portScanSubscription?.cancel();
    _portConnectionSubscription?.cancel();
    controller?.dispose();
    super.dispose();
  }

  Future<void> _connectPortMatrix() async {
    if (_isConnectingPortMatrix) return;
    setState(() {
      _isConnectingPortMatrix = true;
      _portMatrixStatus = 'Подключение...';
    });

    final supported = await _portMatrixRepository.isBluetoothSupported();
    if (!supported) {
      if (!mounted) return;
      setState(() {
        _isConnectingPortMatrix = false;
        _portMatrixStatus = 'Bluetooth не поддерживается';
      });
      return;
    }

    final enabled = await _portMatrixRepository.isBluetoothEnabled();
    if (!enabled) {
      if (!mounted) return;
      setState(() {
        _isConnectingPortMatrix = false;
        _portMatrixStatus = 'Включите Bluetooth на устройстве';
      });
      return;
    }

    PortMatrixDevice? targetDevice = _portMatrixRepository.defaultDevice;
    if (targetDevice == null) {
      targetDevice = await showPortMatrixDeviceSheet(
        // ignore: use_build_context_synchronously
        context: context,
        repository: _portMatrixRepository,
      );
      if (targetDevice == null) {
        if (!mounted) return;
        setState(() {
          _isConnectingPortMatrix = false;
          _portMatrixStatus = 'Устройство не выбрано';
        });
        return;
      }
    }

    final connected = await _portMatrixRepository.connectAndSaveDefault(
      device: targetDevice,
    );

    if (!mounted) return;
    setState(() {
      _isConnectingPortMatrix = false;
      _isPortMatrixConnected = connected;
      _portMatrixStatus =
          connected ? 'Подключен: ${targetDevice!.name}' : 'Ошибка подключения';
    });
  }

  Future<void> _tryAutoConnectPortMatrix() async {
    if (_portMatrixRepository.defaultDevice == null ||
        _portMatrixRepository.isConnected) {
      return;
    }
    setState(() {
      _isConnectingPortMatrix = true;
      _portMatrixStatus = 'Автоподключение...';
    });
    final connected = await _portMatrixRepository.connectToDefaultDevice();
    if (!mounted) return;
    setState(() {
      _isConnectingPortMatrix = false;
      _isPortMatrixConnected = connected;
      _portMatrixStatus = connected
          ? 'Подключен: ${_portMatrixRepository.defaultDevice!.name}'
          : 'Не удалось автоподключиться';
    });
  }

  void _showPortScanToast(String code) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text('Port Matrix: отсканирован код $code'),
        backgroundColor: AppColor.blue,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// Закрытие сессии с лоадером
  void _closeSession() {
    _closeSessionAsync();
  }

  /// Асинхронное закрытие сессии.
  /// FTP/интернет не блокируют выход: сначала локальное закрытие, потом уход с экрана.
  void _closeSessionAsync() async {
    setState(() {
      _isClosingSession = true;
    });

    try {
      final userRepo = Get.find<UserRepository>();
      final message = await userRepo.closeSession();

      bloc.add(CloseSessionEvent());

      // PopScope(canPop: false) блокирует GoRouter.pop — уходим через go.
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      final info = message;
      context.go('/main');

      if (info.isNotEmpty) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(info),
            duration: const Duration(seconds: 4),
            backgroundColor: AppColor.blueFon2,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isClosingSession = false;
        });
      }
    }
  }

  /// Начало сканирования DataMatrix (только этот формат).
  void startScanning() async {
    _cameraScanResult = null;
    isLoading = true;
    setState(() {});
    try {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => ScanScreen(
            formats: const [BarcodeFormat.dataMatrix],
            scanKind: ScanKind.dataMatrix,
            ttId: bloc.state.curSession.id,
            onScan: (Barcode scanResult) {
              _cameraScanResult = scanResult;
            },
          ),
        ),
      );

      final scan = _cameraScanResult;
      if (scan == null || scan.rawValue == null) {
        error = 'Ошибка сканирования';
        setState(() {});
      } else {
        Logger.i('result >>. ${scan.rawValue} === ${scan.format}');
        bloc.add(AddMatrixEvent(id: scan.rawValue!));
      }
    } finally {
      if (mounted) {
        isLoading = false;
        setState(() {});
      }
    }
    await Future.delayed(const Duration(seconds: 8));
    error = '';
    if (mounted) {
      setState(() {});
    }
  }

  /// Сканирование только PDF417.
  void startPdf417Scanning() async {
    _cameraScanResult = null;
    isLoading = true;
    setState(() {});
    try {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => ScanScreen(
            formats: const [BarcodeFormat.pdf417],
            scanKind: ScanKind.pdf417,
            ttId: bloc.state.curSession.id,
            onScan: (Barcode scanResult) {
              _cameraScanResult = scanResult;
            },
          ),
        ),
      );

      final scan = _cameraScanResult;
      if (scan == null || scan.rawValue == null) {
        error = 'Ошибка сканирования';
        setState(() {});
      } else {
        Logger.i('result PDF417 >>. ${scan.rawValue}');
        bloc.add(AddMatrixEvent(id: scan.rawValue!));
      }
    } finally {
      if (mounted) {
        isLoading = false;
        setState(() {});
      }
    }
    await Future.delayed(const Duration(seconds: 8));
    error = '';
    if (mounted) {
      setState(() {});
    }
  }

  /// отмена сканирования
  void exitScanning() {
    bloc.add(UndoMatrixEvent());

    if (context.mounted) {
      // PopScope(canPop: false) блокирует pop — уходим через go.
      context.go('/main');
    }
  }

  Future<void> _editScannedCode(BuildContext context, String code) async {
    final controller = TextEditingController(text: code);
    await showModalContent(
      context,
      'Редактирование кода',
      BestFormField(
        iconPath: 'assets/svg/reader.svg',
        hint: 'Код DataMatrix / PDF417',
        controller: controller,
        keyboardType: TextInputType.text,
        isCapitalization: false,
        validator: (v) =>
            (v == null || v.trim().isEmpty) ? 'Укажите код' : null,
      ),
      () => Navigator.pop(context),
      () {
        final next = controller.text.trim();
        if (next.isEmpty || next == code) {
          Navigator.pop(context);
          return;
        }
        bloc.add(UpdateMatrixCodeEvent(oldCode: code, newCode: next));
        Navigator.pop(context);
      },
      butText: 'Сохранить',
    );
  }

  Future<void> _deleteScannedCode(BuildContext context, String code) async {
    final ok = await showAppConfirmAlert(
      context,
      title: 'Удалить код?',
      message: 'Удалить отсканированный код из списка ТТ?',
      confirmText: 'Удалить',
    );
    if (ok) {
      bloc.add(DeleteMatrixCodeEvent(code: code));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          return;
        }
      },
      child: BlocBuilder<MainBloc, MainState>(
          bloc: bloc,
          buildWhen: (previous, current) {
            return true;
          },
          builder: (context, state) {
            final lastSession = state.dayHystorySession.listSessions.isEmpty
                ? null
                : state.dayHystorySession.listSessions.last;
            final canFinishSession =
                lastSession != null && lastSession.hasScannedCodes;

            return Scaffold(
              extendBodyBehindAppBar: true,
              appBar: AppBars(
                title: 'ТТ ${state.curSession.id}',
                isBack: false,
                isLeft: true,
                showLogButton: true,
              ),
              body: Stack(
                children: [
                  Container(
                    height: MediaQuery.of(context).size.height,
                    width: MediaQuery.of(context).size.width,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 40),
                    color: AppColor.blueFon,
                    child: (state.dayHystorySession.listSessions.isEmpty)
                        ? const EmptySession()
                        : _ScannedPositionsList(
                            dataMatrix: state.dayHystorySession.listSessions
                                .last.dataMatrix,
                            onEditCode: (code) => _editScannedCode(context, code),
                            onDeleteCode: (code) =>
                                _deleteScannedCode(context, code),
                          ),
                  ),
                  Positioned(
                    bottom: 10,
                    left: 20,
                    child: Column(
                      children: [
                        ButtonWide(
                          text: 'Сканировать DataMatrix',
                          iconPath: 'assets/svg/reader.svg',
                          opaqueBackground: true,
                          onPressed: startScanning,
                        ),
                        const Gap(12),
                        ButtonWide(
                          text: 'Сканировать PDF417',
                          iconPath: 'assets/svg/reader.svg',
                          opaqueBackground: true,
                          onPressed: startPdf417Scanning,
                        ),
                        const Gap(12),
                        ButtonWide(
                          text: _isConnectingPortMatrix
                              ? 'Подключение Port Matrix...'
                              : _isPortMatrixConnected
                                  ? 'Port Matrix подключен'
                                  : 'Портматрикс',
                          iconPath: 'assets/svg/reader.svg',
                          opaqueBackground: true,
                          onPressed: _connectPortMatrix,
                        ),
                        const Gap(8),
                        SizedBox(
                          width: MediaQuery.of(context).size.width - 40,
                          child: Text(
                            _portMatrixStatus,
                            style:
                                AppText.text12.copyWith(color: AppColor.white),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const Gap(20),
                        ButtonWide(
                          text: _isClosingSession
                              ? 'Завершение...'
                              : 'Закончить сканирование в ТТ',
                          iconPath: 'assets/svg/exit.svg',
                          isEnable: canFinishSession && !_isClosingSession,
                          opaqueBackground: true,
                          onPressed: _closeSession,
                        ),
                        if (!canFinishSession && lastSession != null) ...[
                          const Gap(8),
                          SizedBox(
                            width: MediaQuery.of(context).size.width - 40,
                            child: Text(
                              'Для завершения отсканируйте хотя бы один код '
                              'или нажмите «Отменить сканирование ТТ».',
                              style: AppText.text12.copyWith(
                                color: AppColor.white.withValues(alpha: 0.85),
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                        const Gap(20),
                        ButtonWide(
                          text: 'Отменить сканирование ТТ',
                          iconPath: 'assets/svg/undo.svg',
                          opaqueBackground: true,
                          onPressed: exitScanning,
                        ),
                        const Gap(10),
                        // Убираем показ ошибок на странице ТТ
                      ],
                    ),
                  ),
                  if (isLoading || _isClosingSession)
                    const Center(
                        child: CircularProgressIndicator.adaptive(
                            valueColor:
                                AlwaysStoppedAnimation<Color>(AppColor.white))),
                ],
              ),
            );
          }),
    );
  }
}

/// Список отсканированных позиций товара в ТТ — без построения сотен виджетов сразу.
class _ScannedPositionsList extends StatelessWidget {
  final List<String> dataMatrix;
  final ValueChanged<String> onEditCode;
  final ValueChanged<String> onDeleteCode;

  const _ScannedPositionsList({
    required this.dataMatrix,
    required this.onEditCode,
    required this.onDeleteCode,
  });

  @override
  Widget build(BuildContext context) {
    final count = dataMatrix.length;
    return CustomScrollView(
      slivers: [
        const SliverToBoxAdapter(child: Gap(70)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColor.blueFon2,
                borderRadius: AppDif.borderRadius10,
                border:
                    Border.all(color: AppColor.white.withValues(alpha: 0.3)),
              ),
              child: Text(
                'Кодов сохранено: $count',
                style: AppText.text12.copyWith(color: AppColor.white),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.only(bottom: 320),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final code = dataMatrix[count - 1 - index];
                return _ScannedCodeTile(
                  key: ValueKey('$index-$code'),
                  code: code,
                  onEdit: () => onEditCode(code),
                  onDelete: () => onDeleteCode(code),
                );
              },
              childCount: count,
            ),
          ),
        ),
      ],
    );
  }
}

class _ScannedCodeTile extends StatelessWidget {
  final String code;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _ScannedCodeTile({
    super.key,
    required this.code,
    required this.onEdit,
    required this.onDelete,
  });

  /// Показываем хвост кода — ТА видит последние символы.
  static String _displayCode(String raw) {
    final t = raw.trim();
    const keep = 28;
    if (t.length <= keep) return t;
    return '…${t.substring(t.length - keep)}';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: MediaQuery.of(context).size.width - 50,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: AppColor.blueFon2,
        borderRadius: AppDif.borderRadius10,
      ),
      child: Row(
        children: [
          SvgPicture.asset('assets/svg/reader.svg', width: 16),
          const Gap(8),
          Expanded(
            child: Text(
              _displayCode(code),
              maxLines: 1,
              overflow: TextOverflow.clip,
              textAlign: TextAlign.left,
              style: AppText.text12.copyWith(color: AppColor.white),
            ),
          ),
          const Gap(6),
          _IconAction(icon: Icons.edit, onTap: onEdit),
          const Gap(6),
          _IconAction(icon: Icons.delete_outline, onTap: onDelete),
        ],
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _IconAction({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(
          color: AppColor.white,
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        child: Center(
          child: Icon(icon, size: 18, color: Colors.black),
        ),
      ),
    );
  }
}
