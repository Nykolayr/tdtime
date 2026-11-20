import 'dart:convert';
import 'dart:io';

import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tdtime/common/export_archive_store.dart';
import 'package:tdtime/common/tt_id_parser.dart';
import 'package:tdtime/data/api/api.dart';
import 'package:tdtime/data/drift/app_database.dart';
import 'package:tdtime/data/drift/history_drift_repository.dart';
import 'package:tdtime/data/local_data.dart';
import 'package:tdtime/domain/models/hystory_sessions.dart';
import 'package:tdtime/domain/models/session.dart';
import 'package:tdtime/domain/models/user.dart';
import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:get/get.dart';
import 'package:tdtime/domain/repository/routers_repository.dart';
import 'package:tdtime/presentation/screens/main/bloc/main_bloc.dart';

/// репо для юзера
class UserRepository {
  static const emptySessionCloseMessage =
      'Нельзя завершить ТТ без отсканированных кодов. '
      'Отсканируйте хотя бы один код или нажмите «Отменить сканирование ТТ».';

  User user = User.initial();
  String get id => user.id;
  bool get isReg => user.id.isNotEmpty;
  HystorySessions get lastDay => hystorySessions.last;
  List<HystorySessions> hystorySessions = [];

  late final HistoryDriftRepository _historyStore;

  static final UserRepository _instance = UserRepository._internal();

  UserRepository._internal();

  factory UserRepository() => _instance;

  Future<bool> deleteUser() async {
    return false;
  }

  Future<bool> getUser() async {
    return false;
  }

  /// Начальная загрузка пользователя из локального хранилища
  Future init() async {
    _historyStore = HistoryDriftRepository(Get.find<AppDatabase>());
    await loadUserFromLocal();
    try {
      await _historyStore.migrateFromPrefsIfNeeded();
      hystorySessions = await _historyStore.loadAllDays();
      if (hystorySessions.isEmpty) {
        final d = HystorySessions.init();
        hystorySessions.add(d);
        await _historyStore.insertNewDay(d);
      }
    } catch (e) {
      Logger.e('error load history from Drift $e');
      final fallback = HystorySessions.init();
      hystorySessions = [fallback];
      try {
        await _historyStore.insertNewDay(fallback);
      } catch (e2) {
        Logger.e('insertNewDay after history load error: $e2');
      }
    }

    // Проверяем, есть ли неотправленные сессии в предыдущих днях
    await _checkForUnsentSessions();

    // Архив с FTP поднимаем из injects после регистрации Api — здесь не ждём сеть.
    Logger.i(
      'lastDay init sessions=${lastDay.listSessions.length} state=${lastDay.state}',
    );
  }

  /// Новый «день» при смене маршрута (выбор дня недели).
  Future<void> addNewRouteDay() async {
    final d = HystorySessions.init();
    hystorySessions.add(d);
    await _historyStore.insertNewDay(d);
  }

  /// Пустой закрытый день после [closeDay] (логика главного экрана).
  Future<void> appendClosedEmptyDayAfterDayClose() async {
    final newDay = HystorySessions.init();
    newDay.state = StateSession.close;
    hystorySessions.add(newDay);
    await _historyStore.insertNewDay(newDay);
  }

  /// Проверка неотправленных сессий при инициализации
  Future<void> _checkForUnsentSessions() async {
    bool hasUnsentSessions = false;

    for (var day in hystorySessions) {
      for (var session in day.listSessions) {
        if (session.state == StateSession.close && !session.isUploaded) {
          hasUnsentSessions = true;
          break;
        }
      }
      if (hasUnsentSessions) break;
    }

    if (hasUnsentSessions) {
      Logger.w('Обнаружены неотправленные сессии при инициализации');
      // Здесь можно добавить логику для показа экрана с неотправленными сессиями
    }
  }

  /// Получение всех неотправленных сессий по дням
  Map<String, dynamic> getAllUnsentSessions() {
    Map<String, List<SessionScan>> unsentByDay = {};
    int totalUnsent = 0;

    for (var day in hystorySessions) {
      List<SessionScan> unsentSessions = day.listSessions
          .where(
            (session) =>
                session.state == StateSession.close &&
                !session.isUploaded &&
                session.hasScannedCodes,
          )
          .toList();

      if (unsentSessions.isNotEmpty) {
        String dayKey = day.getFormattedDateTime();
        unsentByDay[dayKey] = unsentSessions;
        totalUnsent += unsentSessions.length;
      }
    }

    return {
      'unsentByDay': unsentByDay,
      'totalUnsent': totalUnsent,
      'hasUnsent': totalUnsent > 0,
    };
  }

  bool _isSessionReadyForUpload(SessionScan session) =>
      session.id.trim().isNotEmpty && session.hasScannedCodes;

  Future<Map<String, dynamic>> _ftpPayloadFor(SessionScan session) async {
    PackageInfo info;
    try {
      info = Get.find<PackageInfo>();
    } catch (_) {
      info = await PackageInfo.fromPlatform();
    }
    final platform = Platform.isIOS
        ? 'ios'
        : (Platform.isAndroid ? 'android' : 'other');
    return {
      'FIO': '${user.family} ${user.name} ${user.patron}',
      'ID': user.id,
      'APP_VERSION': info.version,
      'APP_BUILD': info.buildNumber,
      'APP_PLATFORM': platform,
      'TT_INFO': session.toMapForFtp(),
    };
  }

  String _ftpFileNameFor(SessionScan session) =>
      '${session.id}_${session.time.microsecondsSinceEpoch}.json';

  /// Выгрузка на FTP (боевой user_app) + локальный архив со статусом FTP.
  Future<String> _uploadSessionToFtp(SessionScan session) async {
    if (!_isSessionReadyForUpload(session)) {
      Logger.w(
        'Пропуск выгрузки сессии ${session.id}: нет отсканированных кодов',
      );
      return 'Пропуск: нет кодов для выгрузки';
    }
    final payload = await _ftpPayloadFor(session);
    final codes = (payload['TT_INFO'] as Map)['DataMatrix'] as List?;
    if (codes == null || codes.isEmpty) {
      Logger.w('Пропуск выгрузки сессии ${session.id}: пустой DataMatrix');
      return 'Пропуск: пустой DataMatrix';
    }

    final fileName = _ftpFileNameFor(session);
    final dayFolder = ExportArchiveStore.dateFolder(session.time);
    // Локальный архив до FTP — статус pending, потом обновим.
    try {
      await ExportArchiveStore.save(
        userId: user.id,
        fileName: fileName,
        jsonBody: jsonEncode(payload),
        at: session.time,
        ftpStatus: ExportFtpStatus.pending,
      );
    } catch (e) {
      Logger.w('Локальный архив JSON: $e');
    }

    final answer = await Api().uploadSessionExport(
      data: payload,
      fileName: fileName,
      userId: user.id,
      dayFolder: dayFolder,
    );

    try {
      await ExportArchiveStore.updateFtpStatus(
        userId: user.id,
        fileName: fileName,
        at: session.time,
        status: answer.isEmpty
            ? ExportFtpStatus.success
            : ExportFtpStatus.failed,
        error: answer.isEmpty ? null : answer,
      );
    } catch (e) {
      Logger.w('Локальный архив: статус FTP: $e');
    }

    return answer;
  }

  /// Отправка всех неотправленных сессий для конкретного дня
  Future<String> uploadSessionsForDay(String dayKey) async {
    Logger.i('Отправка сессий для дня: $dayKey');

    try {
      hystorySessions = await _historyStore.loadAllDays();
    } catch (e) {
      Logger.w('uploadSessionsForDay: reload history: $e');
    }

    int successCount = 0;
    int failCount = 0;
    String lastError = '';

    for (var day in hystorySessions) {
      String currentDayKey = day.getFormattedDateTime();
      if (currentDayKey == dayKey) {
        for (var session in day.listSessions) {
          if (session.state == StateSession.close &&
              !session.isUploaded &&
              session.hasScannedCodes) {
            try {
              final answer = await _uploadSessionToFtp(session);
              if (answer.isEmpty) {
                session.isUploaded = true;
                await _historyStore.persistSessionFlags(session);
                successCount++;
                Logger.i('Сессия ${session.id} успешно отправлена');
              } else {
                failCount++;
                lastError = answer;
                Logger.w('Не удалось отправить сессию ${session.id}: $answer');
              }
            } catch (e) {
              failCount++;
              lastError = e.toString();
              Logger.e('Ошибка при отправке сессии ${session.id}: $e');
            }
          }
        }
        break;
      }
    }

    if (successCount == 0 && failCount == 0) {
      return 'Нет сессий для выгрузки за этот день';
    }
    if (failCount == 0) {
      return '';
    }
    return 'Отправлено: $successCount, Ошибок: $failCount. Последняя ошибка: $lastError';
  }

  /// удаление сессии
  Future<void> deleteMatrix({required String id}) async {
    final day = hystorySessions.last;
    final dayDbId = day.driftDayRowId;
    day.listSessions.removeWhere((e) => e.id == id);
    day.state = StateSession.open;
    if (dayDbId != null) {
      await _historyStore.deleteSessionByTtIdOnDay(dayDbId, id);
    }
  }

  /// отмена сканирования
  Future<void> undoMatrix() async {
    final day = hystorySessions.last;
    if (day.listSessions.isEmpty) return;
    day.listSessions.removeLast();
    day.state = StateSession.open;
    final dayDbId = day.driftDayRowId;
    if (dayDbId != null) {
      await _historyStore.deleteLastSessionOnDay(dayDbId);
    }
  }

  /// Обновление ID сессии
  Future<String> updateSessionId({
    required String oldId,
    required String newId,
  }) async {
    final session = lastDay.listSessions.firstWhereOrNull((e) => e.id == oldId);
    if (session == null) {
      return 'Сессия не найдена!';
    }

    final existingSession = lastDay.listSessions.firstWhereOrNull(
      (e) => e.id == newId,
    );
    if (existingSession != null) {
      return 'Сессия с таким ID уже существует!';
    }

    session.id = newId;
    final rid = session.driftRowId;
    if (rid != null) {
      await _historyStore.updateSessionTtId(rid, newId);
    }
    return '';
  }

  /// закрытие сессии.
  /// Offline-first: сначала локально закрываем ТТ, FTP — лучшая попытка, не блокер.
  Future<String> closeSession() async {
    if (lastDay.listSessions.isEmpty) {
      return 'Нет активной сессии для завершения.';
    }

    final session = lastDay.listSessions.last;
    if (!_isSessionReadyForUpload(session)) {
      return emptySessionCloseMessage;
    }

    // 1) Локально закрываем сразу — пользователь не должен зависеть от FTP.
    session.state = StateSession.close;
    session.isUploaded = false;
    await _historyStore.persistSessionFlags(session);
    Logger.i('closeSession: ТТ ${session.id} закрыта локально, пробуем FTP...');

    // 2) Попытка выгрузки; любой сбой — только инфо, сессия уже закрыта.
    String answer = '';
    try {
      answer = await _uploadSessionToFtp(session).timeout(
        const Duration(seconds: 55),
        onTimeout: () {
          return 'FTP: таймаут 55 сек';
        },
      );
    } catch (e) {
      answer = e.toString();
      Logger.e('closeSession: FTP исключение: $e');
    }

    if (answer.isEmpty) {
      session.isUploaded = true;
      await _historyStore.persistSessionFlags(session);
      Logger.i('Сессия ${session.id} успешно отправлена на сервер');
      return '';
    }

    Logger.w('FTP загрузка не удалась, данные сохранены локально: $answer');
    return 'Сохранено на устройстве. На сервер отправим при связи.';
  }

  /// закрытие дня.
  /// Неотправленные сессии не блокируют: день закрываем локально, retry — best effort.
  Future<String> closeDay() async {
    lastDay.state = StateSession.close;
    final did = lastDay.driftDayRowId;
    if (did != null) {
      await _historyStore.updateDayState(did, StateSession.close);
    }

    try {
      await _retryFailedUploads().timeout(const Duration(seconds: 90));
    } catch (e) {
      Logger.w('closeDay: retry выгрузки прерван/ошибка: $e');
    }

    return '';
  }

  /// Повторная отправка всех неотправленных сессий
  Future<void> _retryFailedUploads() async {
    Logger.i('Попытка повторной отправки неотправленных сессий...');

    for (var day in hystorySessions) {
      for (var session in day.listSessions) {
        if (session.state == StateSession.close &&
            !session.isUploaded &&
            session.hasScannedCodes) {
          try {
            final answer = await _uploadSessionToFtp(session);
            if (answer.isEmpty) {
              session.isUploaded = true;
              await _historyStore.persistSessionFlags(session);
              Logger.i('Сессия ${session.id} успешно отправлена повторно');
            } else {
              Logger.w(
                'Не удалось повторно отправить сессию ${session.id}: $answer',
              );
            }
          } catch (e) {
            Logger.e('Ошибка при повторной отправке сессии ${session.id}: $e');
          }
        }
      }
    }
  }

  /// Проверка статуса отправки сессий за сегодня (+ коды).
  Map<String, dynamic> getTodayUploadStatus() {
    int totalClosed = 0;
    int uploaded = 0;
    int pending = 0;
    int codesTotal = 0;
    int codesUploaded = 0;
    int codesPending = 0;
    int openTT = 0;

    for (var session in lastDay.listSessions) {
      final codeCount = session.dataMatrix
          .where((c) => c.trim().isNotEmpty)
          .length;
      if (session.state == StateSession.close && session.hasScannedCodes) {
        totalClosed++;
        codesTotal += codeCount;
        if (session.isUploaded) {
          uploaded++;
          codesUploaded += codeCount;
        } else {
          pending++;
          codesPending += codeCount;
        }
      } else if (session.hasScannedCodes) {
        // открытая/в работе — тоже считаем сохранённые коды
        codesTotal += codeCount;
        openTT++;
      }
    }

    return {
      'totalClosed': totalClosed,
      'uploaded': uploaded,
      'pending': pending,
      'openTT': openTT,
      'allUploaded': totalClosed > 0 && pending == 0,
      'codesTotal': codesTotal,
      'codesUploaded': codesUploaded,
      'codesPending': codesPending,
    };
  }

  /// Повторная выгрузка закрытой сессии (есть на FTP → перезапись).
  Future<String> resendSession(SessionScan session) async {
    if (!_isSessionReadyForUpload(session)) {
      return 'Нет кодов для выгрузки';
    }
    if (session.state != StateSession.close) {
      return 'Сначала завершите ТТ';
    }
    final answer = await _uploadSessionToFtp(session);
    if (answer.isEmpty) {
      session.isUploaded = true;
      await _historyStore.persistSessionFlags(session);
    }
    return answer;
  }

  /// Восстановление архива JSON с FTP (после переустановки) + импорт в историю.
  Future<void> restoreExportArchiveFromFtp() async {
    if (user.id.isEmpty) return;
    try {
      Logger.i('restoreExportArchiveFromFtp: старт для ${user.id}');
      final items = await Api()
          .downloadUserArchive(
            userId: user.id,
            days: ExportArchiveStore.retentionDays,
          )
          .timeout(const Duration(seconds: 45), onTimeout: () => []);

      var imported = 0;
      for (final item in items) {
        final fileName = item['_archiveFileName']?.toString() ?? '';
        final day = item['_archiveDay']?.toString() ?? '';
        final body = item['_archiveBody']?.toString();
        if (fileName.isNotEmpty && body != null) {
          final dayDt = DateTime.tryParse(day) ?? DateTime.now();
          await ExportArchiveStore.save(
            userId: user.id,
            fileName: fileName,
            jsonBody: body,
            at: dayDt,
          );
        }
        if (await _importSessionFromArchiveJson(item)) {
          imported++;
        }
      }
      Logger.i(
        'restoreExportArchiveFromFtp: файлов=${items.length}, импорт сессий=$imported',
      );
    } catch (e) {
      Logger.w('restoreExportArchiveFromFtp: $e');
    }
  }

  Future<bool> _importSessionFromArchiveJson(Map<String, dynamic> json) async {
    try {
      final tt = json['TT_INFO'];
      if (tt is! Map) return false;
      final ttMap = Map<String, dynamic>.from(tt);
      final ttId = (ttMap['ID_TT'] ?? '').toString().trim();
      if (ttId.isEmpty) return false;

      final codesRaw = ttMap['DataMatrix'];
      final codes = <String>[];
      if (codesRaw is List) {
        for (final c in codesRaw) {
          final s = c?.toString().trim() ?? '';
          if (s.isNotEmpty) codes.add(s);
        }
      }
      if (codes.isEmpty) return false;

      // Уже есть такая закрытая сессия с кодами — не дублируем.
      for (final day in hystorySessions) {
        for (final s in day.listSessions) {
          if (s.id == ttId && s.hasScannedCodes) {
            return false;
          }
        }
      }

      DateTime sessionTime = DateTime.now();
      final dtRaw = (ttMap['DATE_TIME'] ?? '').toString();
      // формат dd.mm.yyyy HH:mm
      final m = RegExp(
        r'(\d{2})\.(\d{2})\.(\d{4})\s+(\d{2}):(\d{2})',
      ).firstMatch(dtRaw);
      if (m != null) {
        sessionTime = DateTime(
          int.parse(m.group(3)!),
          int.parse(m.group(2)!),
          int.parse(m.group(1)!),
          int.parse(m.group(4)!),
          int.parse(m.group(5)!),
        );
      }

      double lat = 0, lng = 0;
      final gprs = (ttMap['GPRS'] ?? '').toString().split(',');
      if (gprs.length >= 2) {
        lat = double.tryParse(gprs[0].trim()) ?? 0;
        lng = double.tryParse(gprs[1].trim()) ?? 0;
      }

      // День: ищем по календарной дате или создаём.
      HystorySessions? day;
      for (final d in hystorySessions) {
        if (d.time.year == sessionTime.year &&
            d.time.month == sessionTime.month &&
            d.time.day == sessionTime.day) {
          day = d;
          break;
        }
      }
      if (day == null) {
        day = HystorySessions.init();
        day.time = DateTime(
          sessionTime.year,
          sessionTime.month,
          sessionTime.day,
        );
        day.state = StateSession.close;
        hystorySessions.add(day);
        await _historyStore.insertNewDay(day);
      }

      final session = SessionScan.init();
      session.id = ttId;
      session.time = sessionTime;
      session.state = StateSession.close;
      session.isUploaded = true;
      session.dataMatrix = codes;
      session.position = Position(
        latitude: lat,
        longitude: lng,
        timestamp: sessionTime,
        accuracy: 0,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
        isMocked: false,
        floor: null,
      );
      day.addSession(session);
      await _historyStore.insertSessionForDay(day, session);
      final dayId = day.driftDayRowId;
      final sid = session.driftRowId;
      if (dayId != null && sid != null) {
        for (var i = 0; i < codes.length; i++) {
          await _historyStore.appendScanLine(
            dayId: dayId,
            sessionDriftId: sid,
            sortIndex: i,
            code: codes[i],
          );
        }
      }
      return true;
    } catch (e) {
      Logger.w('_importSessionFromArchiveJson: $e');
      return false;
    }
  }

  /// Принудительная отправка всех неотправленных сессий
  Future<String> forceUploadAllSessions() async {
    Logger.i('Принудительная отправка всех неотправленных сессий...');

    try {
      hystorySessions = await _historyStore.loadAllDays();
    } catch (e) {
      Logger.w('forceUpload: reload history: $e');
    }

    int successCount = 0;
    int failCount = 0;
    String lastError = '';

    for (var day in hystorySessions) {
      for (var session in day.listSessions) {
        if (session.state == StateSession.close &&
            !session.isUploaded &&
            session.hasScannedCodes) {
          try {
            final answer = await _uploadSessionToFtp(session);
            if (answer.isEmpty) {
              session.isUploaded = true;
              await _historyStore.persistSessionFlags(session);
              successCount++;
              Logger.i('Сессия ${session.id} успешно отправлена');
            } else {
              failCount++;
              lastError = answer;
              Logger.w('Не удалось отправить сессию ${session.id}: $answer');
            }
          } catch (e) {
            failCount++;
            lastError = e.toString();
            Logger.e('Ошибка при отправке сессии ${session.id}: $e');
          }
        }
      }
    }

    if (successCount == 0 && failCount == 0) {
      return 'Нет неотправленных сессий с кодами';
    }
    if (failCount == 0) {
      return '';
    }
    return 'Отправлено: $successCount, Ошибок: $failCount. Последняя ошибка: $lastError';
  }

  /// Если «последний день» относится к вчерашней дате — создаём новый.
  /// Иначе утренние сканы прикрепляются ко вчерашней записи дня.
  Future<void> _ensureTodayDay() async {
    final now = DateTime.now();
    final t = lastDay.time;
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return;
    }
    final d = HystorySessions.init();
    hystorySessions.add(d);
    await _historyStore.insertNewDay(d);
    Logger.i('_ensureTodayDay: новый день ${d.time} (старый $t)');
  }

  /// Добавление сессии
  Future<String> addHystorySessions({
    required String id,
    required String sessionId,
    required Position position,
  }) async {
    await _ensureTodayDay();
    // Блокируем только незакрытую сессию с тем же ID.
    // Закрытую ТТ можно открыть снова (повторный визит в тот же день).
    final openSame = lastDay.listSessions.firstWhereOrNull(
      (e) =>
          e.state != StateSession.close &&
          (e.id == sessionId || TtIdParser.idsMatch(e.id, sessionId)),
    );
    Logger.i(
      'addHystorySessions ${lastDay.listSessions.length} sessionId=$sessionId, ttId=$id, position=$position',
    );
    if (openSame != null) {
      return 'Эта ТТ уже открыта. Сначала закончите текущее сканирование.';
    } else {
      SessionScan tempSession = SessionScan.init();
      tempSession.id = sessionId; // Используем уникальный ID сессии
      tempSession.position = position;
      tempSession.time = DateTime.now();
      Logger.i(
        'addHystorySessions: ДО добавления lastDay.listSessions.length = ${lastDay.listSessions.length}',
      );
      Logger.i(
        'addHystorySessions: ДО добавления hystorySessions.last.listSessions.length = ${hystorySessions.last.listSessions.length}',
      );
      lastDay.addSession(tempSession);
      lastDay.state = StateSession.open;
      Logger.i(
        'addHystorySessions: после добавления lastDay.listSessions.length = ${lastDay.listSessions.length}',
      );
      Logger.i(
        'addHystorySessions: после добавления hystorySessions.last.listSessions.length = ${hystorySessions.last.listSessions.length}',
      );
      await _historyStore.insertSessionForDay(lastDay, tempSession);
    }
    return '';
  }

  /// Добавление DataMatrix в сессию
  Future<String> addMatrix({required String id}) async {
    final code = id.trim();
    if (code.isEmpty) {
      return 'Пустой код сканирования';
    }
    if (hystorySessions.last.listSessions.last.dataMatrix.contains(code)) {
      return 'Этот DataMatrix вы уже сканировали!';
    }
    hystorySessions.last.listSessions.last.dataMatrix.add(code);
    hystorySessions.last.state = StateSession.inwork;
    final day = hystorySessions.last;
    final session = day.listSessions.last;
    final dayId = day.driftDayRowId;
    final sid = session.driftRowId;
    if (dayId != null && sid != null) {
      await _historyStore.appendScanLine(
        dayId: dayId,
        sessionDriftId: sid,
        sortIndex: session.dataMatrix.length - 1,
        code: code,
      );
    } else {
      Logger.e('addMatrix: нет drift id у дня или сессии');
    }
    return '';
  }

  /// Замена кода DataMatrix в текущей (последней) сессии.
  Future<String> updateMatrixCode({
    required String oldCode,
    required String newCode,
  }) async {
    final day = hystorySessions.last;
    if (day.listSessions.isEmpty) return 'Нет открытой сессии';
    final session = day.listSessions.last;
    if (session.state == StateSession.close) {
      return 'Сессия уже закрыта';
    }
    final from = oldCode.trim();
    final to = newCode.trim();
    if (from.isEmpty || to.isEmpty) return 'Пустой код';
    if (from == to) return '';
    final idx = session.dataMatrix.indexOf(from);
    if (idx < 0) return 'Код не найден';
    if (session.dataMatrix.contains(to)) {
      return 'Такой код уже есть в списке';
    }
    session.dataMatrix[idx] = to;
    final sid = session.driftRowId;
    if (sid != null) {
      await _historyStore.updateScanLineCode(
        sessionDriftId: sid,
        oldCode: from,
        newCode: to,
      );
    }
    return '';
  }

  /// Удаление кода DataMatrix из текущей (последней) сессии.
  Future<String> deleteMatrixCode({required String code}) async {
    final day = hystorySessions.last;
    if (day.listSessions.isEmpty) return 'Нет открытой сессии';
    final session = day.listSessions.last;
    if (session.state == StateSession.close) {
      return 'Сессия уже закрыта';
    }
    final target = code.trim();
    if (target.isEmpty) return 'Пустой код';
    final removed = session.dataMatrix.remove(target);
    if (!removed) return 'Код не найден';
    final sid = session.driftRowId;
    if (sid != null) {
      await _historyStore.deleteScanLineCode(sessionDriftId: sid, code: target);
    }
    return '';
  }

  /// Удаление пользователя из локального хранилища и инициализация
  Future clearUser() async {
    await LocalData().clear();
    user = User.initial();
    hystorySessions.clear();
    await _historyStore.clearAll();
    final d = HystorySessions.init();
    hystorySessions.add(d);
    await _historyStore.insertNewDay(d);
    Logger.i('lastDay ${lastDay.toJson()}');
  }

  /// авторизация пользователя
  Future<bool> authUser({required User userIn}) async {
    user = userIn;

    /// после авторизации загружаем данные из RoutersRepository
    bool dataLoaded = await Get.find<RoutersRepository>().init();

    if (!dataLoaded) {
      // Данные не загружены - НЕ переходим дальше
      return false;
    }

    // Только после успешной загрузки данных проверяем первый заход
    Get.find<MainBloc>().add(CheckFirstLoginEvent());
    Get.find<MainBloc>().add(LoadRoutersEvent());
    await saveUserToLocal();
    // Архив выгрузок с FTP → локально + история (после переустановки).
    // Не блокируем вход надолго.
    // ignore: unawaited_futures
    restoreExportArchiveFromFtp().then((_) {
      try {
        Get.find<MainBloc>().add(LoadUnsentSessionsEvent());
        Get.find<MainBloc>().add(GetDayProgressEvent());
      } catch (_) {}
    });
    return true;
  }

  /// Проверка первого входа пользователя
  Future<void> checkFirstLogin() async {
    // Проверяем, есть ли сохраненные данные о последнем открытом дне
    final lastOpened = await Get.find<RoutersRepository>()
        .loadLastOpenedWeekDay();

    if (lastOpened == null) {
      // Это первый заход - нужно показать выбор дня
      Logger.i('Первый заход пользователя, нужно показать выбор дня');
      // Здесь можно добавить флаг или событие для показа экрана выбора дня
      // Пока что просто логируем
    } else {
      Logger.i('Пользователь уже работал ранее, последний день: $lastOpened');
    }
  }

  Future<bool> userEdit() async {
    return false;
  }

  /// Загрузка пользователя из локального хранилища
  Future<void> loadUserFromLocal() async {
    try {
      final data = await LocalData.loadJson(key: LocalDataKey.user);
      Logger.e('loadUserFromLocal $data');
      if (data['error'] == null) {
        user = User.fromJson(data);
      } else {
        await saveUserToLocal();
      }
    } catch (e) {
      Logger.e('user error $e');
      try {
        await saveUserToLocal();
      } catch (e) {
        Logger.e('saveUserToLocal error $e');
      }
    }
  }

  /// Сохранение пользователя в локальное хранилище
  Future<void> saveUserToLocal() async {
    await LocalData.saveJson(json: user.toJson(), key: LocalDataKey.user);
  }
}
