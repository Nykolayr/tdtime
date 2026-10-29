import 'package:flutter/material.dart';
import 'package:gap/gap.dart';
import 'package:get/get.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tdtime/common/app_share.dart';
import 'package:tdtime/common/export_archive_store.dart';
import 'package:tdtime/domain/repository/user_repository.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/app_bar.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';

/// История попыток выгрузки в user_app (для 1С), 7 дней.
class FtpUploadHistoryPage extends StatefulWidget {
  const FtpUploadHistoryPage({super.key});

  @override
  State<FtpUploadHistoryPage> createState() => _FtpUploadHistoryPageState();
}

class _FtpUploadHistoryPageState extends State<FtpUploadHistoryPage> {
  List<_FtpAttemptRow> _rows = [];
  bool _loading = true;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final userId = Get.find<UserRepository>().user.id;
      final files = userId.isEmpty
          ? <LocalExportFile>[]
          : await ExportArchiveStore.listLocal(userId);
      final rows = files
          .map(
            (f) => _FtpAttemptRow(
              fileName: f.fileName,
              status: f.ftpStatus,
              at: f.ftpUpdatedAt ?? f.modified,
              errorShort: _shortError(f.ftpError),
              errorFull: f.ftpError,
            ),
          )
          .toList()
        ..sort((a, b) => b.at.compareTo(a.at));
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _rows = [];
        _loading = false;
      });
    }
  }

  Future<void> _shareZip() async {
    if (_sharing || _rows.isEmpty) return;
    setState(() => _sharing = true);
    try {
      final userId = Get.find<UserRepository>().user.id;
      final zip = await ExportArchiveStore.buildZipForShare(userId);
      if (!mounted) return;
      if (zip == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось собрать ZIP')),
        );
        return;
      }
      await shareXFilesFromContext(
        context,
        files: [
          XFile(
            zip.path,
            mimeType: 'application/zip',
            name: zip.uri.pathSegments.last,
          ),
        ],
        subject: 'ТД Время — история выгрузок',
        text: 'Архив JSON выгрузок (${_rows.length} файлов)',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка шаринга: $e')),
      );
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  static String? _shortError(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final s = raw.toLowerCase();
    if (s.contains('timeout') || s.contains('таймаут')) {
      return 'таймаут';
    }
    if (s.contains('socket') ||
        s.contains('network') ||
        s.contains('connection refused') ||
        s.contains('подключен')) {
      return 'нет связи';
    }
    if (s.contains('не удалось перейти') || s.contains('cwd')) {
      return 'каталог';
    }
    if (s.contains('connect вернул false')) {
      return 'нет FTP';
    }
    if (s.contains('пустой') || s.contains('0 байт')) {
      return 'пустой файл';
    }
    if (s.contains('upload') || s.contains('stor')) {
      return 'ошибка upload';
    }
    final one = raw.replaceAll('\n', ' ').trim();
    return one.length > 22 ? '${one.substring(0, 20)}…' : one;
  }

  void _showFullError(_FtpAttemptRow row) {
    final text = (row.errorFull ?? row.errorShort ?? '').trim();
    if (text.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ошибка выгрузки'),
        content: SingleChildScrollView(
          child: SelectableText('${row.fileName}\n\n$text'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColor.blueFon,
      appBar: AppBars(
        title: 'История выгрузок',
        isBack: true,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
            child: Text(
              'Попытки отправки в user_app за 7 дней. '
              'Нажми на ERROR — полный текст.',
              style: AppText.text10.copyWith(
                color: AppColor.white.withValues(alpha: 0.7),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AppColor.white),
                  )
                : _rows.isEmpty
                    ? Center(
                        child: Text(
                          'Пока нет попыток выгрузки',
                          style:
                              AppText.text12.copyWith(color: AppColor.white),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                          itemCount: _rows.length,
                          separatorBuilder: (_, _) => const Gap(2),
                          itemBuilder: (context, index) {
                            final row = _rows[index];
                            return InkWell(
                              onTap: row.status == ExportFtpStatus.failed
                                  ? () => _showFullError(row)
                                  : null,
                              child: _FtpAttemptLine(row: row),
                            );
                          },
                        ),
                      ),
          ),
          if (!_loading && _rows.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: ButtonWide(
                text: _sharing ? 'Готовим ZIP…' : 'Поделиться',
                iconPath: 'assets/svg/reader.svg',
                isEnable: !_sharing,
                onPressed: _shareZip,
              ),
            ),
        ],
      ),
    );
  }
}

class _FtpAttemptRow {
  final String fileName;
  final ExportFtpStatus status;
  final DateTime at;
  final String? errorShort;
  final String? errorFull;

  const _FtpAttemptRow({
    required this.fileName,
    required this.status,
    required this.at,
    this.errorShort,
    this.errorFull,
  });
}

class _FtpAttemptLine extends StatelessWidget {
  final _FtpAttemptRow row;

  const _FtpAttemptLine({required this.row});

  @override
  Widget build(BuildContext context) {
    final statusText = switch (row.status) {
      ExportFtpStatus.success => 'OK',
      ExportFtpStatus.failed => 'ERROR',
      ExportFtpStatus.pending => '…',
    };
    final statusColor = switch (row.status) {
      ExportFtpStatus.success => AppColor.green,
      ExportFtpStatus.failed => AppColor.redError,
      ExportFtpStatus.pending => AppColor.yellow,
    };

    final style = AppText.text10.copyWith(
      color: AppColor.white,
      height: 1.2,
      fontSize: 9.5,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              row.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const Gap(6),
          Text(
            statusText,
            style: style.copyWith(
              color: statusColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (row.status == ExportFtpStatus.failed &&
              (row.errorShort ?? '').isNotEmpty) ...[
            const Gap(4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 80),
              child: Text(
                row.errorShort!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.copyWith(color: AppColor.redError),
              ),
            ),
          ],
          const Gap(6),
          Text(
            _fmt(row.at),
            style: style.copyWith(
              color: AppColor.white.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
    );
  }

  static String _fmt(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    final yy = (dt.year % 100).toString().padLeft(2, '0');
    return '${two(dt.hour)}:${two(dt.minute)}  ${two(dt.day)}.${two(dt.month)}.$yy';
  }
}
