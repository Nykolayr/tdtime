import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ftpconnect/ftpconnect.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tdtime/domain/repository/ftp_config_repository.dart';

import 'package:flutter_easylogger/flutter_logger.dart' as logger;

class Api {
  static const Duration _ftpTimeout = Duration(seconds: 12);

  Future<FtpCredentials> _credentials() async {
    return Get.find<FtpConfigRepository>().getCredentials();
  }

  /// Проверка подключения к FTP (порт 21, без шифрования), без смены каталога.
  Future<bool> testFtpConnection(String host, String login, String password) async {
    final ftpConnect = FTPConnect(
      host.trim(),
      user: login.trim(),
      pass: password,
      securityType: SecurityType.ftp,
      port: 21,
      showLog: false,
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
      return true;
    } catch (e) {
      logger.Logger.e('testFtpConnection: $e');
      try {
        await ftpConnect.disconnect();
      } catch (_) {}
      return false;
    }
  }

  /// выгрузка сессии — никогда не зависает дольше [_ftpTimeout].
  /// Пустой DataMatrix на FTP не отправляется.
  /// Успех только если uploadFile == true и размер на сервере > 0 и совпадает с локальным.
  Future<String> uploadHystorySessionsToFtp(
      Map<String, dynamic> data, String fileName) async {
    final ttInfo = data['TT_INFO'];
    final codes = ttInfo is Map ? ttInfo['DataMatrix'] : null;
    final hasCodes = codes is List &&
        codes.any((c) => c != null && c.toString().trim().isNotEmpty);
    if (!hasCodes) {
      logger.Logger.w(
          'uploadHystorySessionsToFtp: отказ — пустой DataMatrix, файл $fileName не создаём');
      return 'Отказ: пустой DataMatrix, файл не отправлен';
    }

    final jsonData = jsonEncode(data);
    if (jsonData.trim().isEmpty) {
      return 'Отказ: пустой JSON payload';
    }

    final c = await _credentials();
    logger.Logger.i('data == $jsonData');
    logger.Logger.i('fileName == $fileName');
    logger.Logger.i('Подключение к FTP: ${c.host} с пользователем ${c.login}');

    final ftpConnect = FTPConnect(
      c.host,
      user: c.login,
      pass: c.password,
      securityType: SecurityType.ftp,
      port: 21,
      showLog: true,
    );

    File? tempFile;
    try {
      return await () async {
        logger.Logger.i('Подключение к FTP серверу...');

        final connected = await ftpConnect.connect().timeout(
          _ftpTimeout,
          onTimeout: () {
            throw TimeoutException(
              'FTP подключение превысило таймаут ${_ftpTimeout.inSeconds} секунд',
              _ftpTimeout,
            );
          },
        );
        if (!connected) {
          return 'Ошибка: FTP connect вернул false';
        }
        logger.Logger.i('Успешное подключение к FTP!');

        final directory = await getTemporaryDirectory();
        tempFile = File('${directory.path}/$fileName');
        await tempFile!.writeAsString(jsonData, flush: true);

        final localSize = await tempFile!.length();
        if (localSize <= 0) {
          return 'Отказ: локальный temp-файл пустой (0 байт)';
        }
        logger.Logger.i('Локальный файл готов: $localSize байт');

        ftpConnect.supportIPV6 = true;
        final cwdOk =
            await ftpConnect.changeDirectory('user_app').timeout(_ftpTimeout);
        if (!cwdOk) {
          return 'Ошибка: не удалось перейти в каталог user_app';
        }

        // ftpconnect: Future<bool> — false без exception = тихий провал.
        final uploaded = await ftpConnect
            .uploadFileWithRetry(
              tempFile!,
              pRetryCount: 2,
            )
            .timeout(_ftpTimeout);
        if (!uploaded) {
          await _tryDeleteRemote(ftpConnect, fileName);
          return 'Ошибка: uploadFile вернул false (файл не передан)';
        }

        // STOR может оставить 0-байтный stub при обрыве — проверяем размер на сервере.
        final remoteSize =
            await ftpConnect.sizeFile(fileName).timeout(_ftpTimeout);
        logger.Logger.i(
            'Размер на FTP: remote=$remoteSize, local=$localSize');
        if (remoteSize <= 0) {
          await _tryDeleteRemote(ftpConnect, fileName);
          return 'Ошибка: на FTP файл пустой или отсутствует (size=$remoteSize)';
        }
        if (remoteSize != localSize) {
          await _tryDeleteRemote(ftpConnect, fileName);
          return 'Ошибка: размер на FTP ($remoteSize) ≠ локальному ($localSize)';
        }

        logger.Logger.i('Файл успешно загружен на FTP!');
        await ftpConnect.disconnect();
        await tempFile!.delete();
        tempFile = null;
        return '';
      }()
          .timeout(
        Duration(seconds: _ftpTimeout.inSeconds + 8),
        onTimeout: () {
          throw TimeoutException(
            'FTP операция превысила таймаут',
            _ftpTimeout,
          );
        },
      );
    } catch (e) {
      logger.Logger.e('Ошибка FTP подключения: $e');
      try {
        await _tryDeleteRemote(ftpConnect, fileName);
      } catch (_) {}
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

  Future<void> uploadJsonFile(
      String fileName, Map<String, dynamic> jsonData) async {
    final c = await _credentials();
    final ftpConnect = FTPConnect(
      c.host,
      user: c.login,
      pass: c.password,
      securityType: SecurityType.ftp,
    );

    try {
      await () async {
        final connected = await ftpConnect.connect();
        if (!connected) {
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

        ftpConnect.supportIPV6 = true;
        final cwdUser = await ftpConnect.changeDirectory('user_app');
        if (!cwdUser) {
          throw StateError('Не удалось перейти в user_app');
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

        final uploaded = await ftpConnect.uploadFileWithRetry(
          tempFile,
          pRetryCount: 2,
        );
        if (!uploaded) {
          throw StateError('uploadFile вернул false');
        }

        final remoteSize = await ftpConnect.sizeFile(fileName);
        if (remoteSize <= 0 || remoteSize != localSize) {
          try {
            await ftpConnect.deleteFile(fileName);
          } catch (_) {}
          throw StateError(
              'Размер на FTP некорректен: remote=$remoteSize local=$localSize');
        }

        await ftpConnect.disconnect();
        await tempFile.delete();
      }()
          .timeout(_ftpTimeout);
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
    final ftpConnect = FTPConnect(
      c.host,
      user: c.login,
      pass: c.password,
      securityType: SecurityType.ftp,
    );

    try {
      return await () async {
        await ftpConnect.connect();
        ftpConnect.supportIPV6 = true;
        await ftpConnect.changeDirectory('user_app');
        await ftpConnect.changeDirectory('routes');
        final directory = await getTemporaryDirectory();
        final tempFile = File('${directory.path}/$fileName');
        await tempFile.create();

        await ftpConnect.downloadFile(fileName, tempFile);
        final jsonString = await tempFile.readAsString();
        await tempFile.delete();

        await ftpConnect.disconnect();
        return jsonDecode(jsonString) as Map<String, dynamic>;
      }()
          .timeout(_ftpTimeout);
    } catch (e) {
      logger.Logger.e('Ошибка при скачивании JSON файла: $e');
      try {
        await ftpConnect.disconnect();
      } catch (_) {}
      return {'error': 'Ошибка при скачивании JSON файла $fileName: $e'};
    }
  }
}
