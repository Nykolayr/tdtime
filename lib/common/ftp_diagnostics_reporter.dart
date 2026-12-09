import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tdtime/common/constants.dart';

/// События FTP на redmobi (`POST /api/debug/tdtime-ftp`). Пароль не отправляем.
class FtpDiagnosticsReporter {
  FtpDiagnosticsReporter._();

  static const _successPrefKey = 'ftp_diag_success_sent_v1';

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      headers: {
        'Content-Type': 'application/json',
        'X-Debug-Key': ftpDiagnosticsDebugKey,
      },
    ),
  );

  static void report({
    required String stage,
    required String host,
    required String login,
    String operation = 'ftp',
    String? fileName,
    String? message,
    bool ok = false,
    Map<String, dynamic>? extra,
  }) {
    if (ftpDiagnosticsPostUrl.trim().isEmpty) {
      Logger.w('[FtpDiag] $stage $operation $message');
      return;
    }
    unawaited(
      _send(
        stage: stage,
        host: host,
        login: login,
        operation: operation,
        fileName: fileName,
        message: message,
        ok: ok,
        extra: extra,
      ),
    );
  }

  /// Один успешный FTP с устройства — дальше только ошибки.
  static void reportSuccessOnce({
    required String stage,
    required String host,
    required String login,
    String operation = 'ftp',
    String? fileName,
  }) {
    unawaited(
      _reportSuccessOnce(
        stage: stage,
        host: host,
        login: login,
        operation: operation,
        fileName: fileName,
      ),
    );
  }

  static Future<void> _reportSuccessOnce({
    required String stage,
    required String host,
    required String login,
    required String operation,
    String? fileName,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_successPrefKey) == true) {
        return;
      }
      await prefs.setBool(_successPrefKey, true);
      await _send(
        stage: stage,
        host: host,
        login: login,
        operation: operation,
        fileName: fileName,
        message: 'ok',
        ok: true,
      );
    } catch (e) {
      Logger.w('[FtpDiag] success-once: $e');
    }
  }

  static Future<void> _send({
    required String stage,
    required String host,
    required String login,
    required String operation,
    required bool ok,
    String? fileName,
    String? message,
    Map<String, dynamic>? extra,
  }) async {
    try {
      final info = await PackageInfo.fromPlatform();
      final device = await _deviceFields();
      final vpn = await _vpnFields();
      final body = <String, dynamic>{
        'app': 'tdtime',
        'type': ok ? 'ftp_ok' : 'ftp_fail',
        'ok': ok,
        'at': DateTime.now().toUtc().toIso8601String(),
        'stage': stage,
        'operation': operation,
        'ftpHost': host.trim(),
        'ftpLogin': login.trim(),
        'fileName': fileName,
        'message': message,
        'appVersion': info.version,
        'appBuild': info.buildNumber,
        ...device,
        ...vpn,
        ...?extra,
      };
      Logger.i('[FtpDiag] POST $stage ok=$ok ${message ?? ''}');
      await _dio.post(ftpDiagnosticsPostUrl, data: body);
    } catch (e) {
      Logger.w('[FtpDiag] send failed: $e');
    }
  }

  static Future<Map<String, dynamic>> _deviceFields() async {
    if (kIsWeb) {
      return {'platform': 'web'};
    }
    final plugin = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      final a = await plugin.androidInfo;
      return {
        'platform': 'android',
        'osVersion': 'Android ${a.version.release} (SDK ${a.version.sdkInt})',
        'deviceBrand': a.manufacturer,
        'deviceModel': a.model,
        'deviceName': '${a.manufacturer} ${a.model}'.trim(),
        'carrier': await _carrierName(),
      };
    }
    if (Platform.isIOS) {
      final i = await plugin.iosInfo;
      return {
        'platform': 'ios',
        'osVersion': '${i.systemName} ${i.systemVersion}',
        'deviceBrand': 'Apple',
        'deviceModel': i.utsname.machine,
        'deviceName': i.name,
      };
    }
    return {'platform': 'other'};
  }

  /// Имя мобильного оператора (Android, через MainActivity). Без пермишенов.
  static Future<String?> _carrierName() async {
    try {
      const ch = MethodChannel('com.hpace.tdtime/device');
      final name = await ch.invokeMethod<String>('carrierName');
      return (name == null || name.isEmpty) ? null : name;
    } catch (_) {
      return null;
    }
  }

  /// VPN: Android — tun/ppp/wg интерфейсы; iOS — utun если виден (имя профиля OS не отдаёт).
  static Future<Map<String, dynamic>> _vpnFields() async {
    if (kIsWeb) {
      return {'vpnActive': false, 'vpnHint': 'web'};
    }
    try {
      final names = <String>{};
      for (final ni in await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: true,
      )) {
        final n = ni.name.toLowerCase();
        if (_looksLikeVpn(n)) {
          names.add(ni.name);
        }
      }
      final active = names.isNotEmpty;
      String hint;
      if (Platform.isIOS) {
        hint = active
            ? 'utun/vpn iface: ${names.join(',')}'
            : 'ios: имя VPN-профиля система не отдаёт';
      } else {
        hint = active ? 'iface: ${names.join(',')}' : 'no tun/ppp/wg iface';
      }
      return {
        'vpnActive': active,
        'vpnIfaces': names.toList()..sort(),
        'vpnHint': hint,
      };
    } catch (e) {
      return {'vpnActive': null, 'vpnHint': 'vpn detect failed: $e'};
    }
  }

  static bool _looksLikeVpn(String name) {
    return name.contains('tun') ||
        name.contains('tap') ||
        name.contains('ppp') ||
        name.contains('wg') ||
        name.contains('ipsec') ||
        name.contains('utun') ||
        name.startsWith('vpn');
  }
}
