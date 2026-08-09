import 'package:flutter/material.dart';
import 'package:gap/gap.dart';
import 'package:get/get.dart';
import 'package:tdtime/common/export_archive_store.dart';
import 'package:tdtime/domain/repository/user_repository.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/app_bar.dart';

/// История попыток выгрузки в user_app (для 1С), 7 дней.
class FtpUploadHistoryPage extends StatefulWidget {
  const FtpUploadHistoryPage({super.key});

  @override
  State<FtpUploadHistoryPage> createState() => _FtpUploadHistoryPageState();
}

class _FtpUploadHistoryPageState extends State<FtpUploadHistoryPage> {
  List<_FtpAttemptRow> _rows = [];
  bool _loading = true;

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

  static String? _shortError(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final s = raw.toLowerCase();
    if (s.contains('timeout') || s.contains('таймаут')) {
      return 'таймаут';
    }
    if (s.contains('socket') ||
        s.contains('network') ||
        s.contains('connection') ||
        s.contains('подключен')) {
      return 'нет связи';
    }
    if (s.contains('connect вернул false') || s.contains('ftp')) {
      return 'ошибка FTP';
    }
    if (s.contains('пустой') || s.contains('0 байт')) {
      return 'пустой файл';
    }
    final one = raw.replaceAll('\n', ' ').trim();
    return one.length > 18 ? '${one.substring(0, 16)}…' : one;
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
              'Попытки отправки в user_app за 7 дней',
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
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                          itemCount: _rows.length,
                          separatorBuilder: (_, _) => const Gap(2),
                          itemBuilder: (context, index) {
                            return _FtpAttemptLine(row: _rows[index]);
                          },
                        ),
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

  const _FtpAttemptRow({
    required this.fileName,
    required this.status,
    required this.at,
    this.errorShort,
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
              constraints: const BoxConstraints(maxWidth: 72),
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
