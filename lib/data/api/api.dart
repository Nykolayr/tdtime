import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ftpconnect/ftpconnect.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tdtime/domain/repository/ftp_config_repository.dart';
import 'package:tdtime/common/ftp_diagnostics_reporter.dart';

import 'package:flutter_easylogger/flutter_logger.dart' as logger;

class Api {
  /// Таймаут одной FTP-операции (мобильные сети часто медленнее 12с).
  static const Duration _ftpTimeout = Duration(seconds: 30);

  FtpConfigRepository get _ftpRepo => Get.find<FtpConfigRepository>();

  Future<FtpCredentials> _credentials() async {
    final c = await _ftpRepo.getCredentials();
    logger.Logger.i('FTP creds host=${c.host} login=${c.login}');
    return c;
  }

  FTPConnect _client(FtpCredentials c) {
    return FTPConnect(
      c.host.trim(),
      user: c.login.trim(),
      pass: c.password,
      securityType: SecurityType.ftp,
      port: 21,
      showLog: true,
      timeout: _ftpTimeout.inSeconds,
    );
  }

  Future<bool> _connectReady(FTPConnect ftp) async {
    final connected = await ftp.connect().timeout(_ftpTimeout);
    if (connected != true) {
      logger.Logger.e('FTP connect вернул $connected');
      return false;
    }
    // Боевой FTP — IPv4/PASV; EPSV (supportIPV6) ломает ftpconnect на части iOS/серверов.
    ftp.supportIPV6 = false;
    try {
      await ftp.setTransferType(TransferType.binary);
      logger.Logger.i('FTP setTransferType=binary');
    } catch (e) {
      logger.Logger.w('FTP setTransferType: $e');
    }
    try {
      final reply = await ftp.sendCustomCommand('TYPE I');
      logger.Logger.i('FTP TYPE I reply=$reply');
    } catch (e) {
      logger.Logger.w('FTP TYPE I: $e');
    }
    await _enterLiveUploadDir(ftp);
    try {
      final cwd = await ftp.currentDirectory();
      logger.Logger.i('FTP cwd=$cwd');
    } catch (e) {
      logger.Logger.w('FTP currentDirectory: $e');
    }
    return true;
  }

  void _reportFtpFailure({
    required String stage,
    required String host,
    required String login,
    String operation = 'ftp',
    String? fileName,
    String? message,
  }) {
    FtpDiagnosticsReporter.report(
      stage: stage,
      host: host,
      login: login,
      operation: operation,
      fileName: fileName,
      message: message,
      ok: false,
    );
  }

  void _reportFtpSuccessOnce({
    required String stage,
    required String host,
    required String login,
    String operation = 'ftp',
    String? fileName,
  }) {
    FtpDiagnosticsReporter.reportSuccessOnce(
      stage: stage,
      host: host,
      login: login,
      operation: operation,
      fileName: fileName,
    );
  }

  /// Проверка подключения к FTP (порт 21, без шифрования), без смены каталога.
  Future<bool> testFtpConnection(
    String host,
    String login,
    String password,
  ) async {
    logger.Logger.i('testFtpConnection host=$host login=$login');
    final sw = Stopwatch()..start();
    try {
      final s = await Socket.connect(
        host.trim(),
        21,
        timeout: const Duration(seconds: 8),
      );
      s.destroy();
      FtpDiagnosticsReporter.report(
        stage: 'probe',
        host: host,
        login: login,
        operation: 'tcp21',
        message: 'tcp21 ok ${sw.elapsedMilliseconds}ms',
        ok: true,
      );
    } catch (e) {
      FtpDiagnosticsReporter.report(
        stage: 'probe',
        host: host,
        login: login,
        operation: 'tcp21',
        message: 'tcp21 fail ${sw.elapsedMilliseconds}ms: $e',
      );
    }
    final ftpConnect = FTPConnect(
      host.trim(),
      user: login.trim(),
      pass: password,
      securityType: SecurityType.ftp,
      port: 21,
      showLog: true,
      timeout: _ftpTimeout.inSeconds,
    );
    try {
      await ftpConnect.connect().timeout(
        _ftpTimeout,
        onTimeout: () {
          throw TimeoutException(
            'FTP подключение превысило таймаут ${_ftpTimeout.inSeconds} секунд',
            _ftpTimeout,
          );
        },
      );
      await ftpConnect.disconnect();
      _reportFtpSuccessOnce(
        stage: 'connect',
        host: host,
        login: login,
        operation: 'test_connect',
      );
      return true;
    } catch (e) {
      logger.Logger.e('testFtpConnection: $e');
      _reportFtpFailure(
        stage: 'connect',
        host: host,
        login: login,
        operation: 'test_connect',
        message: e.toString(),
      );
      try {
        await ftpConnect.disconnect();
      } catch (_) {}
      return false;
    }
  }

  /// Legacy-выгрузка только в user_app (без archive).
  /// Успех = uploadFile == true; SIZE — мягкая проверка (не удаляем файл при SIZE fail).
  Future<String> uploadHystorySessionsToFtp(
    Map<String, dynamic> data,
    String fileName,
  ) async {
    final ttInfo = data['TT_INFO'];
    final codes = ttInfo is Map ? ttInfo['DataMatrix'] : null;
    final hasCodes =
        codes is List &&
        codes.any((c) => c != null && c.toString().trim().isNotEmpty);
    if (!hasCodes) {
      logger.Logger.w(
        'uploadHystorySessionsToFtp: отказ — пустой DataMatrix, файл $fileName не создаём',
      );
      return 'Отказ: пустой DataMatrix, файл не отправлен';
    }

    final jsonData = jsonEncode(data);
    if (jsonData.trim().isEmpty) {
      return 'Отказ: пустой JSON payload';
    }

    final FtpCredentials c;
    try {
      c = await _credentials();
    } catch (e) {
      return e.toString();
    }
    logger.Logger.i('fileName == $fileName');
    logger.Logger.i('Подключение к FTP: ${c.host} с пользователем ${c.login}');

    final ftpConnect = _client(c);

    File? tempFile;
    try {
      return await () async {
        if (!await _connectReady(ftpConnect)) {
          return 'Ошибка: FTP connect вернул false';
        }

        final directory = await getTemporaryDirectory();
        tempFile = File('${directory.path}/$fileName');
        await tempFile!.writeAsString(jsonData, flush: true);

        final localSize = await tempFile!.length();
        if (localSize <= 0) {
          return 'Отказ: локальный temp-файл пустой (0 байт)';
        }

        final verifyErr = await _uploadAndVerify(
          ftpConnect,
          tempFile!,
          fileName,
          localSize,
        );
        if (verifyErr != null) return verifyErr;

        await ftpConnect.disconnect();
        await tempFile!.delete();
        tempFile = null;
        return '';
      }().timeout(Duration(seconds: _ftpTimeout.inSeconds + 15));
    } catch (e) {
      logger.Logger.e('Ошибка FTP подключения: $e');
      // Не удаляем remote в catch: STOR мог уже пройти.
      try {
        await ftpConnect.disconnect();
      } catch (_) {}
      return 'Ошибка подключения к серверу: $e';
    } finally {
      try {
        if (tempFile != null && await tempFile!.exists()) {
          await tempFile!.delete();
        }
      } catch (_) {}
    }
  }

  Future<void> _tryDeleteRemote(FTPConnect ftp, String fileName) async {
    try {
      await ftp.deleteFile(fileName);
      logger.Logger.w('Удалён некорректный remote-файл: $fileName');
    } catch (e) {
      logger.Logger.w('Не удалось удалить remote $fileName: $e');
    }
  }

  /// Боевой каталог для 1С. Логин `User_app` часто уже в нужном home —
  /// повторный `CWD user_app` тогда даёт false, хотя заливка в текущий
  /// каталог корректна (так работало до жёсткой проверки CWD).
  Future<void> _enterLiveUploadDir(FTPConnect ftp) async {
    try {
      if (await ftp.changeDirectory('user_app').timeout(_ftpTimeout)) {
        logger.Logger.i('FTP cwd: user_app');
        return;
      }
    } catch (e) {
      logger.Logger.w('FTP cwd user_app: $e');
    }
    try {
      if (await ftp.changeDirectory('/user_app').timeout(_ftpTimeout)) {
        logger.Logger.i('FTP cwd: /user_app');
        return;
      }
    } catch (e) {
      logger.Logger.w('FTP cwd /user_app: $e');
    }
    logger.Logger.w(
      'FTP: CWD user_app не удался — грузим в текущий каталог (home логина)',
    );
  }

  /// Боевая загрузка в user_app (для 1С). Копия в archive/ — отдельно, best-effort.
  Future<String> uploadSessionExport({
    required Map<String, dynamic> data,
    required String fileName,
    required String userId,
    required String dayFolder,
  }) async {
    final ttInfo = data['TT_INFO'];
    final codes = ttInfo is Map ? ttInfo['DataMatrix'] : null;
    final hasCodes =
        codes is List &&
        codes.any((c) => c != null && c.toString().trim().isNotEmpty);
    if (!hasCodes) {
      return 'Отказ: пустой DataMatrix, файл не отправлен';
    }

    final jsonData = jsonEncode(data);
    if (jsonData.trim().isEmpty) {
      return 'Отказ: пустой JSON payload';
    }

    final FtpCredentials c;
    try {
      c = await _credentials();
    } catch (e) {
      return e.toString();
    }
    final ftpConnect = _client(c);

    File? tempFile;
    try {
      final liveResult = await () async {
        if (!await _connectReady(ftpConnect)) {
          const msg = 'Ошибка: FTP connect вернул false';
          _reportFtpFailure(
            stage: 'connect',
            host: c.host,
            login: c.login,
            operation: 'upload_session_export',
            fileName: fileName,
            message: msg,
          );
          return msg;
        }

        final directory = await getTemporaryDirectory();
        tempFile = File('${directory.path}/$fileName');
        await tempFile!.writeAsString(jsonData, flush: true);
        final localSize = await tempFile!.length();
        if (localSize <= 0) {
          return 'Отказ: локальный temp-файл пустой (0 байт)';
        }

        final liveOk = await _uploadAndVerify(
          ftpConnect,
          tempFile!,
          fileName,
          localSize,
        );
        if (liveOk != null) return liveOk;

        await ftpConnect.disconnect();
        return '';
      }().timeout(Duration(seconds: _ftpTimeout.inSeconds + 20));

      if (liveResult.isNotEmpty) {
        _reportFtpFailure(
          stage: 'upload',
          host: c.host,
          login: c.login,
          operation: 'upload_session_export',
          fileName: fileName,
          message: liveResult,
        );
        return liveResult;
      }

      // Наш бэкап archive/ — отдельная сессия, не влияет на успех для 1С.
      try {
        await _uploadArchiveCopy(
          credentials: c,
          tempFile: tempFile!,
          fileName: fileName,
          userId: userId,
          dayFolder: dayFolder,
        ).timeout(const Duration(seconds: 45));
      } catch (e) {
        logger.Logger.w('Архив FTP (не критично): $e');
      }

      _reportFtpSuccessOnce(
        stage: 'upload',
        host: c.host,
        login: c.login,
        operation: 'upload_session_export',
        fileName: fileName,
      );
      return '';
    } catch (e) {
      logger.Logger.e('uploadSessionExport: $e');
      _reportFtpFailure(
        stage: 'upload',
        host: c.host,
        login: c.login,
        operation: 'upload_session_export',
        fileName: fileName,
        message: e.toString(),
      );
      try {
        await ftpConnect.disconnect();
      } catch (_) {}
      return 'Ошибка подключения к серверу: $e';
    } finally {
      try {
        if (tempFile != null && await tempFile!.exists()) {
          await tempFile!.delete();
        }
      } catch (_) {}
    }
  }

  Future<void> _uploadArchiveCopy({
    required FtpCredentials credentials,
    required File tempFile,
    required String fileName,
    required String userId,
    required String dayFolder,
  }) async {
    final ftp = _client(credentials);
    try {
      if (!await _connectReady(ftp)) return;

      final archErr = await _ensureArchivePath(
        ftp,
        userId: userId,
        dayFolder: dayFolder,
      );
      if (archErr != null) {
        logger.Logger.w('Архив FTP: $archErr');
        return;
      }

      final localSize = await tempFile.length();
      final archOk = await _uploadAndVerify(ftp, tempFile, fileName, localSize);
      if (archOk != null) {
        logger.Logger.w('Копия в archive не удалась: $archOk');
      }
    } finally {
      try {
        await ftp.disconnect();
      } catch (_) {}
    }
  }

  /// STOR во временное имя → SIZE → rename в финальное.
  /// При fail: DELE temp, до 2 полных попыток. Финальный `.json` только после проверки.
  Future<String?> _uploadAndVerify(
    FTPConnect ftp,
    File file,
    String fileName,
    int localSize,
  ) async {
    final staging = '$fileName.uploading';
    String? lastErr;

    for (var attempt = 1; attempt <= 2; attempt++) {
      logger.Logger.i(
        'FTP upload attempt=$attempt staging=$staging final=$fileName '
        'localSize=$localSize',
      );
      await _tryDeleteRemote(ftp, staging);

      final uploaded = await ftp
          .uploadFileWithRetry(file, pRemoteName: staging, pRetryCount: 2)
          .timeout(_ftpTimeout);
      logger.Logger.i('STOR $staging uploadFileWithRetry=$uploaded');
      if (!uploaded) {
        lastErr = 'Ошибка: uploadFile вернул false';
        await _tryDeleteRemote(ftp, staging);
        continue;
      }

      final sizeErr = await _verifyRemoteSize(ftp, staging, localSize);
      if (sizeErr != null) {
        lastErr = sizeErr;
        continue;
      }

      // На части серверов RNTO на существующий файл падает — убираем старый.
      await _tryDeleteRemote(ftp, fileName);
      try {
        final renamed = await ftp
            .rename(staging, fileName)
            .timeout(_ftpTimeout);
        if (renamed != true) {
          lastErr = 'Ошибка: rename $staging → $fileName вернул false';
          await _tryDeleteRemote(ftp, staging);
          continue;
        }
        logger.Logger.i('FTP rename OK $staging → $fileName');
      } catch (e) {
        lastErr = 'Ошибка rename $staging → $fileName: $e';
        await _tryDeleteRemote(ftp, staging);
        continue;
      }

      final finalErr = await _verifyRemoteSize(ftp, fileName, localSize);
      if (finalErr != null) {
        lastErr = finalErr;
        continue;
      }
      return null;
    }

    return lastErr ?? 'Ошибка выгрузки FTP';
  }

  /// Успех только если SIZE > 0 и совпадает с локальным.
  /// Иначе DELE (stub) и ошибка. Перед повторным SIZE — TYPE I.
  Future<String?> _verifyRemoteSize(
    FTPConnect ftp,
    String fileName,
    int localSize,
  ) async {
    Future<int> readSize() async {
      try {
        return await ftp.sizeFile(fileName).timeout(_ftpTimeout);
      } catch (e) {
        logger.Logger.w('SIZE exception $fileName: $e');
        return -1;
      }
    }

    var remoteSize = await readSize();
    if (remoteSize <= 0) {
      try {
        await ftp.setTransferType(TransferType.binary);
        final reply = await ftp.sendCustomCommand('TYPE I');
        logger.Logger.i('FTP TYPE I retry after SIZE=$remoteSize reply=$reply');
      } catch (e) {
        logger.Logger.w('FTP TYPE I retry: $e');
      }
      remoteSize = await readSize();
    }
    logger.Logger.i('SIZE $fileName remote=$remoteSize local=$localSize');

    if (remoteSize <= 0) {
      await _tryDeleteRemote(ftp, fileName);
      return 'Ошибка: на FTP нет SIZE>0 (SIZE=$remoteSize), stub удалён';
    }
    if (remoteSize != localSize) {
      await _tryDeleteRemote(ftp, fileName);
      return 'Ошибка: SIZE ($remoteSize) ≠ local ($localSize), файл удалён';
    }
    return null;
  }

  Future<String?> _ensureArchivePath(
    FTPConnect ftp, {
    required String userId,
    required String dayFolder,
  }) async {
    try {
      // Из user_app поднимаемся/создаём archive/...
      // После live upload мы в user_app.
      await _ensureDir(ftp, 'archive');
      if (!await ftp.changeDirectory('archive')) {
        return 'не удалось войти в archive';
      }
      final safeUser = userId.trim().replaceAll(RegExp(r'[^\w\-.]'), '_');
      await _ensureDir(ftp, safeUser);
      if (!await ftp.changeDirectory(safeUser)) {
        return 'не удалось войти в archive/$safeUser';
      }
      await _ensureDir(ftp, dayFolder);
      if (!await ftp.changeDirectory(dayFolder)) {
        return 'не удалось войти в archive/.../$dayFolder';
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<void> _ensureDir(FTPConnect ftp, String name) async {
    try {
      await ftp.makeDirectory(name);
    } catch (_) {
      // уже существует
    }
  }

  /// Скачивает архив пользователя за последние [days] дней в локальное хранилище.
  /// Возвращает список тел JSON (для импорта в историю).
  Future<List<Map<String, dynamic>>> downloadUserArchive({
    required String userId,
    int days = 7,
  }) async {
    final result = <Map<String, dynamic>>[];
    final c = await _credentials();
    final ftpConnect = _client(c);

    try {
      await () async {
        if (!await _connectReady(ftpConnect)) return;
        if (!await ftpConnect.changeDirectory('archive')) return;
        final safeUser = userId.trim().replaceAll(RegExp(r'[^\w\-.]'), '_');
        if (!await ftpConnect.changeDirectory(safeUser)) return;

        final dayDirs = await ftpConnect.listDirectoryContentOnlyNames();
        final cutoff = DateTime.now().subtract(Duration(days: days));
        final wanted = <String>[];
        for (final name in dayDirs) {
          final clean = name.replaceAll('/', '').replaceAll('\\', '').trim();
          if (clean.isEmpty || clean == '.' || clean == '..') continue;
          final dt = DateTime.tryParse(clean);
          if (dt == null) continue;
          if (!dt.isBefore(DateTime(cutoff.year, cutoff.month, cutoff.day))) {
            wanted.add(clean);
          }
        }
        wanted.sort();

        for (final day in wanted) {
          if (!await ftpConnect.changeDirectory(day)) continue;
          try {
            final names = await ftpConnect.listDirectoryContentOnlyNames();
            for (final rawName in names) {
              final fileName = rawName
                  .replaceAll('/', '')
                  .replaceAll('\\', '')
                  .trim();
              if (!fileName.endsWith('.json')) continue;
              final tmp = await getTemporaryDirectory();
              final local = File('${tmp.path}/restore_$fileName');
              try {
                if (await local.exists()) await local.delete();
                await local.create();
                final ok = await ftpConnect.downloadFile(fileName, local);
                if (ok != true) continue;
                final body = await local.readAsString();
                final decoded = jsonDecode(body);
                if (decoded is Map<String, dynamic>) {
                  result.add({
                    ...decoded,
                    '_archiveFileName': fileName,
                    '_archiveDay': day,
                    '_archiveBody': body,
                  });
                } else if (decoded is Map) {
                  result.add({
                    ...Map<String, dynamic>.from(decoded),
                    '_archiveFileName': fileName,
                    '_archiveDay': day,
                    '_archiveBody': body,
                  });
                }
              } catch (e) {
                logger.Logger.w('download archive $fileName: $e');
              } finally {
                try {
                  if (await local.exists()) await local.delete();
                } catch (_) {}
              }
            }
          } finally {
            await ftpConnect.changeDirectory('..');
          }
        }

        await ftpConnect.disconnect();
      }().timeout(const Duration(seconds: 45));
    } catch (e) {
      logger.Logger.e('downloadUserArchive: $e');
      try {
        await ftpConnect.disconnect();
      } catch (_) {}
    }
    return result;
  }

  Future<void> uploadJsonFile(
    String fileName,
    Map<String, dynamic> jsonData,
  ) async {
    final c = await _credentials();
    final ftpConnect = _client(c);

    try {
      await () async {
        if (!await _connectReady(ftpConnect)) {
          throw StateError('FTP connect вернул false');
        }

        final directory = await getTemporaryDirectory();
        final tempFile = File('${directory.path}/$fileName');
        final payload = jsonEncode(jsonData);
        await tempFile.writeAsString(payload, flush: true);
        final localSize = await tempFile.length();
        if (localSize <= 0) {
          throw StateError('Локальный temp-файл пустой');
        }

        try {
          await ftpConnect.makeDirectory('routes');
        } catch (e) {
          logger.Logger.e('Ошибка при создании директории routes: $e');
        }

        final cwdRoutes = await ftpConnect.changeDirectory('routes');
        if (!cwdRoutes) {
          throw StateError('Не удалось перейти в routes');
        }

        final sizeErr = await _uploadAndVerify(
          ftpConnect,
          tempFile,
          fileName,
          localSize,
        );
        if (sizeErr != null) {
          throw StateError(sizeErr);
        }

        await ftpConnect.disconnect();
        await tempFile.delete();
      }().timeout(_ftpTimeout);
    } catch (e) {
      logger.Logger.e('Ошибка при загрузке JSON файла: $e');
      try {
        await ftpConnect.disconnect();
      } catch (_) {}
      rethrow;
    }
  }

  Future<Map<String, dynamic>> downloadJsonFile(String fileName) async {
    final c = await _credentials();
    final ftpConnect = _client(c);

    try {
      return await () async {
        if (!await _connectReady(ftpConnect)) {
          throw StateError('FTP connect вернул false');
        }
        await ftpConnect.changeDirectory('routes');
        final directory = await getTemporaryDirectory();
        final tempFile = File('${directory.path}/$fileName');
        await tempFile.create();

        await ftpConnect.downloadFile(fileName, tempFile);
        final jsonString = await tempFile.readAsString();
        await tempFile.delete();

        await ftpConnect.disconnect();
        return jsonDecode(jsonString) as Map<String, dynamic>;
      }().timeout(_ftpTimeout);
    } catch (e) {
      logger.Logger.e('Ошибка при скачивании JSON файла: $e');
      try {
        await ftpConnect.disconnect();
      } catch (_) {}
      return {'error': 'Ошибка при скачивании JSON файла $fileName: $e'};
    }
  }
}
