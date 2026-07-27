import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:path_provider/path_provider.dart';

/// Локальный архив JSON-выгрузок (7 дней).
class ExportArchiveStore {
  ExportArchiveStore._();

  static const retentionDays = 7;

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

  /// Сохраняет JSON локально: export_archive/{userId}/{yyyy-MM-dd}/{fileName}
  static Future<File> save({
    required String userId,
    required String fileName,
    required String jsonBody,
    DateTime? at,
  }) async {
    final day = dateFolder(at ?? DateTime.now());
    final root = await _rootForUser(userId);
    final dir = Directory('${root.path}/$day');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file = File('${dir.path}/$fileName');
    await file.writeAsString(jsonBody, flush: true);
    await prune(userId);
    return file;
  }

  static Future<void> prune(String userId) async {
    try {
      final root = await _rootForUser(userId);
      final cutoff = DateTime.now().subtract(const Duration(days: retentionDays));
      await for (final entity in root.list()) {
        if (entity is! Directory) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        final parts = name.split('-');
        if (parts.length != 3) continue;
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
          if (f is! File || !f.path.endsWith('.json')) continue;
          final name = f.path.split(Platform.pathSeparator).last;
          result.add(LocalExportFile(
            fileName: name,
            dayFolder: dayName,
            path: f.path,
            modified: await f.lastModified(),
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

  /// Собирает все локальные JSON в ZIP: `{день}/{имя}.json`.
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

class LocalExportFile {
  final String fileName;
  final String dayFolder;
  final String path;
  final DateTime modified;

  const LocalExportFile({
    required this.fileName,
    required this.dayFolder,
    required this.path,
    required this.modified,
  });
}
