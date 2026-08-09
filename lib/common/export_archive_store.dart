import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:path_provider/path_provider.dart';

/// Статус боевой выгрузки в user_app (не archive/).
enum ExportFtpStatus {
  pending,
  success,
  failed,
}

/// Локальный архив JSON-выгрузок (7 дней) + sidecar статуса FTP.
class ExportArchiveStore {
  ExportArchiveStore._();

  static const retentionDays = 7;
  static const _metaSuffix = '.ftp.json';

  static Future<Directory> _rootForUser(String userId) async {
    final docs = await getApplicationDocumentsDirectory();
    final safe = _safeId(userId);
    final dir = Directory('${docs.path}/export_archive/$safe');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static String _safeId(String id) =>
      id.trim().replaceAll(RegExp(r'[^\w\-.]'), '_');

  static String dateFolder(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-'
      '${dt.month.toString().padLeft(2, '0')}-'
      '${dt.day.toString().padLeft(2, '0')}';

  static String _metaPathForJson(String jsonPath) => '$jsonPath$_metaSuffix';

  /// Сохраняет JSON локально: export_archive/{userId}/{yyyy-MM-dd}/{fileName}
  /// и sidecar со статусом FTP (по умолчанию pending).
  static Future<File> save({
    required String userId,
    required String fileName,
    required String jsonBody,
    DateTime? at,
    ExportFtpStatus ftpStatus = ExportFtpStatus.pending,
    String? ftpError,
  }) async {
    final day = dateFolder(at ?? DateTime.now());
    final root = await _rootForUser(userId);
    final dir = Directory('${root.path}/$day');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file = File('${dir.path}/$fileName');
    await file.writeAsString(jsonBody, flush: true);
    await _writeMeta(
      file.path,
      ExportFtpMeta(
        status: ftpStatus,
        error: ftpError,
        updatedAt: DateTime.now(),
        targetPath: 'user_app/$fileName',
      ),
    );
    await prune(userId);
    return file;
  }

  /// Обновляет sidecar статуса боевой FTP-выгрузки.
  static Future<void> updateFtpStatus({
    required String userId,
    required String fileName,
    required DateTime at,
    required ExportFtpStatus status,
    String? error,
  }) async {
    try {
      final day = dateFolder(at);
      final root = await _rootForUser(userId);
      final jsonPath = '${root.path}/$day/$fileName';
      if (!await File(jsonPath).exists()) {
        Logger.w('updateFtpStatus: нет файла $jsonPath');
        return;
      }
      await _writeMeta(
        jsonPath,
        ExportFtpMeta(
          status: status,
          error: error,
          updatedAt: DateTime.now(),
          targetPath: 'user_app/$fileName',
        ),
      );
    } catch (e) {
      Logger.w('ExportArchiveStore.updateFtpStatus: $e');
    }
  }

  static Future<void> _writeMeta(String jsonPath, ExportFtpMeta meta) async {
    final metaFile = File(_metaPathForJson(jsonPath));
    await metaFile.writeAsString(jsonEncode(meta.toJson()), flush: true);
  }

  static Future<ExportFtpMeta?> _readMeta(String jsonPath) async {
    try {
      final metaFile = File(_metaPathForJson(jsonPath));
      if (!await metaFile.exists()) return null;
      final decoded = jsonDecode(await metaFile.readAsString());
      if (decoded is Map) {
        return ExportFtpMeta.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> prune(String userId) async {
    try {
      final root = await _rootForUser(userId);
      final cutoff =
          DateTime.now().subtract(const Duration(days: retentionDays));
      await for (final entity in root.list()) {
        if (entity is! Directory) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        final dt = DateTime.tryParse(name);
        if (dt == null) continue;
        if (dt.isBefore(DateTime(cutoff.year, cutoff.month, cutoff.day))) {
          await entity.delete(recursive: true);
          Logger.i('ExportArchiveStore: удалена папка $name');
        }
      }
    } catch (e) {
      Logger.w('ExportArchiveStore.prune: $e');
    }
  }

  /// Все локальные JSON за период retention.
  static Future<List<LocalExportFile>> listLocal(String userId) async {
    final result = <LocalExportFile>[];
    try {
      final root = await _rootForUser(userId);
      if (!await root.exists()) return result;
      await for (final dayDir in root.list()) {
        if (dayDir is! Directory) continue;
        final dayName = dayDir.path.split(Platform.pathSeparator).last;
        await for (final f in dayDir.list()) {
          if (f is! File) continue;
          final name = f.path.split(Platform.pathSeparator).last;
          if (!name.endsWith('.json') || name.endsWith(_metaSuffix)) continue;
          final meta = await _readMeta(f.path);
          result.add(LocalExportFile(
            fileName: name,
            dayFolder: dayName,
            path: f.path,
            modified: await f.lastModified(),
            ftpStatus: meta?.status ?? ExportFtpStatus.pending,
            ftpError: meta?.error,
            ftpUpdatedAt: meta?.updatedAt,
          ));
        }
      }
      result.sort((a, b) => b.modified.compareTo(a.modified));
    } catch (e) {
      Logger.w('ExportArchiveStore.listLocal: $e');
    }
    return result;
  }

  static Future<String?> readBody(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return null;
      return f.readAsString();
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? tryDecode(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// Собирает все локальные JSON в ZIP: `{день}/{имя}.json` (+ sidecar статуса).
  static Future<File?> buildZipForShare(String userId) async {
    final files = await listLocal(userId);
    if (files.isEmpty) return null;

    final archive = Archive();
    for (final f in files) {
      try {
        final bytes = await File(f.path).readAsBytes();
        if (bytes.isEmpty) continue;
        archive.addFile(
          ArchiveFile(
            '${f.dayFolder}/${f.fileName}',
            bytes.length,
            bytes,
          ),
        );
        final metaPath = _metaPathForJson(f.path);
        final metaFile = File(metaPath);
        if (await metaFile.exists()) {
          final metaBytes = await metaFile.readAsBytes();
          archive.addFile(
            ArchiveFile(
              '${f.dayFolder}/${f.fileName}$_metaSuffix',
              metaBytes.length,
              metaBytes,
            ),
          );
        }
      } catch (e) {
        Logger.w('buildZipForShare skip ${f.fileName}: $e');
      }
    }
    if (archive.isEmpty) return null;

    final encoded = ZipEncoder().encode(archive);
    if (encoded == null || encoded.isEmpty) return null;

    final tmp = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final out = File(
      '${tmp.path}/tdtime_export_${_safeId(userId)}_$stamp.zip',
    );
    await out.writeAsBytes(encoded, flush: true);
    Logger.i('buildZipForShare: ${out.path} (${files.length} json)');
    return out;
  }
}

class ExportFtpMeta {
  final ExportFtpStatus status;
  final String? error;
  final DateTime updatedAt;
  final String targetPath;

  const ExportFtpMeta({
    required this.status,
    required this.updatedAt,
    required this.targetPath,
    this.error,
  });

  Map<String, dynamic> toJson() => {
        'ftpStatus': status.name,
        'ftpError': error,
        'ftpAt': updatedAt.toIso8601String(),
        'targetPath': targetPath,
      };

  factory ExportFtpMeta.fromJson(Map<String, dynamic> json) {
    final raw = (json['ftpStatus'] ?? 'pending').toString();
    final status = ExportFtpStatus.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => ExportFtpStatus.pending,
    );
    return ExportFtpMeta(
      status: status,
      error: json['ftpError']?.toString(),
      updatedAt: DateTime.tryParse(json['ftpAt']?.toString() ?? '') ??
          DateTime.now(),
      targetPath: json['targetPath']?.toString() ?? 'user_app',
    );
  }
}

class LocalExportFile {
  final String fileName;
  final String dayFolder;
  final String path;
  final DateTime modified;
  final ExportFtpStatus ftpStatus;
  final String? ftpError;
  final DateTime? ftpUpdatedAt;

  const LocalExportFile({
    required this.fileName,
    required this.dayFolder,
    required this.path,
    required this.modified,
    this.ftpStatus = ExportFtpStatus.pending,
    this.ftpError,
    this.ftpUpdatedAt,
  });

  String get ftpStatusLabel {
    switch (ftpStatus) {
      case ExportFtpStatus.success:
        return 'FTP: отправлено';
      case ExportFtpStatus.failed:
        return 'FTP: ошибка';
      case ExportFtpStatus.pending:
        return 'FTP: ожидает';
    }
  }
}
