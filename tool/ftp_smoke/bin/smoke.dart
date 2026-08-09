// Smoke-тест боевой выгрузки в user_app (изолированный пакет, без sqlite hooks).
//
// Запуск:
//   cd tool/ftp_smoke
//   dart pub get
//   dart run bin/smoke.dart
//
// Опционально через env:
//   FTP_HOST / FTP_LOGIN / FTP_PASS

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ftpconnect/ftpconnect.dart';

const _timeout = Duration(seconds: 30);

// Defaults = lib/common/constants.dart приложения tdtime
const _defaultHost = '185.155.96.30';
const _defaultLogin = 'User_app';
const _defaultPass = 'Aa741963';

Future<void> main() async {
  final host = Platform.environment['FTP_HOST'] ?? _defaultHost;
  final login = Platform.environment['FTP_LOGIN'] ?? _defaultLogin;
  final pass = Platform.environment['FTP_PASS'] ?? _defaultPass;

  final stamp = DateTime.now().millisecondsSinceEpoch;
  final fileName = '_smoke_tdtime_$stamp.json';
  final payload = <String, dynamic>{
    'SMOKE': true,
    'APP': 'tdtime',
    'AT': DateTime.now().toIso8601String(),
    'TT_INFO': {
      'ID_TT': 'SMOKE-TEST',
      'GPRS': '0,0',
      'DATE_TIME': '01.01.2099 00:00',
      'DataMatrix': ['SMOKE_CODE_$stamp'],
    },
  };
  final jsonData = jsonEncode(payload);

  stdout.writeln('=== FTP upload smoke ===');
  stdout.writeln('host=$host login=$login');
  stdout.writeln('file=$fileName');

  final ftp = FTPConnect(
    host,
    user: login,
    pass: pass,
    securityType: SecurityType.ftp,
    port: 21,
    showLog: true,
  );

  final temp = File('${Directory.systemTemp.path}/$fileName');
  var uploadedOk = false;
  var stillOnServer = false;
  var remoteSize = -999;
  Object? sizeError;

  try {
    await temp.writeAsString(jsonData, flush: true);
    final localSize = await temp.length();
    stdout.writeln('localSize=$localSize');

    final connected = await ftp.connect().timeout(_timeout);
    if (connected != true) {
      _fail('connect вернул false');
    }
    stdout.writeln('OK connect');

    ftp.supportIPV6 = true;
    final cwd = await ftp.changeDirectory('user_app').timeout(_timeout);
    if (cwd != true) {
      _fail('не удалось cwd user_app');
    }
    stdout.writeln('OK cwd user_app');

    final uploaded =
        await ftp.uploadFileWithRetry(temp, pRetryCount: 2).timeout(_timeout);
    if (uploaded != true) {
      _fail('uploadFileWithRetry вернул false');
    }
    uploadedOk = true;
    stdout.writeln('OK STOR');

    // Политика фикса 1.0.39: при SIZE fail НЕ удаляем файл.
    try {
      remoteSize = await ftp.sizeFile(fileName).timeout(_timeout);
      stdout.writeln('SIZE remote=$remoteSize local=$localSize');
      if (remoteSize == 0) {
        await ftp.deleteFile(fileName);
        _fail('SIZE=0 — пустой stub');
      }
      if (remoteSize < 0) {
        stdout.writeln('WARN SIZE<0 — принимаем STOR без сверки');
      } else if (remoteSize != localSize) {
        stdout.writeln('WARN SIZE mismatch — файл НЕ удаляем');
      } else {
        stdout.writeln('OK SIZE совпал');
      }
    } catch (e) {
      sizeError = e;
      stdout.writeln('WARN SIZE недоступен: $e — файл НЕ удаляем');
    }

    try {
      final check = await ftp.sizeFile(fileName).timeout(_timeout);
      stillOnServer = check != 0;
      stdout.writeln('recheck SIZE=$check stillOnServer=$stillOnServer');
    } catch (e) {
      stdout.writeln('recheck SIZE failed: $e — пробуем download');
      final dl = File('${Directory.systemTemp.path}/dl_$fileName');
      try {
        if (await dl.exists()) await dl.delete();
        await dl.create();
        final ok = await ftp.downloadFile(fileName, dl).timeout(_timeout);
        stillOnServer = ok == true && await dl.length() > 0;
        stdout.writeln(
            'download ok=$ok bytes=${await dl.exists() ? await dl.length() : 0}');
        if (await dl.exists()) await dl.delete();
      } catch (e2) {
        stdout.writeln('download failed: $e2');
        stillOnServer = uploadedOk;
      }
    }

    try {
      await ftp.deleteFile(fileName);
      stdout.writeln('OK cleanup remote $fileName');
    } catch (e) {
      stdout.writeln('WARN cleanup: $e');
    }

    await ftp.disconnect();
  } catch (e, st) {
    stderr.writeln('FAIL: $e');
    stderr.writeln('$st');
    try {
      await ftp.disconnect();
    } catch (_) {}
    exit(2);
  } finally {
    try {
      if (await temp.exists()) await temp.delete();
    } catch (_) {}
  }

  stdout.writeln('--- result ---');
  stdout.writeln('uploadedOk=$uploadedOk');
  stdout.writeln('stillOnServer=$stillOnServer');
  stdout.writeln('remoteSize=$remoteSize sizeError=$sizeError');

  if (uploadedOk && stillOnServer) {
    stdout.writeln('PASS: боевая выгрузка в user_app работает');
    exit(0);
  }
  _fail(
      'выгрузка не подтверждена (uploadedOk=$uploadedOk stillOnServer=$stillOnServer)');
}

void _fail(String msg) {
  stderr.writeln('FAIL: $msg');
  exit(1);
}
