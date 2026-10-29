import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:get/get.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tdtime/common/app_share.dart';
import 'package:tdtime/common/export_archive_store.dart';
import 'package:tdtime/domain/repository/user_repository.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/app_bar.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';

/// Просмотр и шаринг локального архива JSON-выгрузок (7 дней).
class ExportArchivePage extends StatefulWidget {
  const ExportArchivePage({super.key});

  @override
  State<ExportArchivePage> createState() => _ExportArchivePageState();
}

class _ExportArchivePageState extends State<ExportArchivePage> {
  final _repo = Get.find<UserRepository>();
  List<LocalExportFile> _files = [];
  bool _loading = true;
  bool _restoring = false;
  bool _sharingZip = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final userId = _repo.user.id;
      final list = userId.isEmpty
          ? <LocalExportFile>[]
          : await ExportArchiveStore.listLocal(userId);
      if (!mounted) return;
      setState(() {
        _files = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _restoreFromFtp() async {
    setState(() => _restoring = true);
    try {
      await _repo.restoreExportArchiveFromFtp();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Архив с FTP обновлён'),
          duration: Duration(seconds: 3),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка восстановления: $e')),
      );
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _openFile(LocalExportFile file) async {
    final body = await ExportArchiveStore.readBody(file.path);
    if (!mounted) return;
    if (body == null || body.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось прочитать файл')),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ExportFileDetailPage(
          title: file.fileName,
          subtitle: '${file.dayFolder} · ${file.ftpStatusLabel}',
          body: body,
          path: file.path,
          ftpStatus: file.ftpStatus,
          ftpError: file.ftpError,
        ),
      ),
    );
  }

  Future<void> _shareAllZip() async {
    if (_sharingZip || _files.isEmpty) return;
    setState(() => _sharingZip = true);
    try {
      final zip = await ExportArchiveStore.buildZipForShare(_repo.user.id);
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
        subject: 'ТД Время — архив выгрузок',
        text: 'Архив JSON выгрузок (${_files.length} файлов)',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка шаринга: $e')),
      );
    } finally {
      if (mounted) setState(() => _sharingZip = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColor.blueFon,
      appBar: const AppBars(
        title: 'Архив выгрузок',
        isBack: true,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Локальные JSON за ${ExportArchiveStore.retentionDays} дней. '
                  'Копии также лежат на FTP в archive/.',
                  style: AppText.text12.copyWith(
                    color: AppColor.white.withValues(alpha: 0.9),
                  ),
                ),
                const Gap(12),
                ButtonWide(
                  text: _restoring
                      ? 'Загрузка с FTP...'
                      : 'Обновить с FTP',
                  iconPath: '',
                  opaqueBackground: true,
                  isEnable: !_restoring && _repo.user.id.isNotEmpty,
                  onPressed: _restoreFromFtp,
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AppColor.white),
                  )
                : _error != null
                    ? Center(
                        child: Text(
                          _error!,
                          style: AppText.text14.copyWith(color: AppColor.white),
                          textAlign: TextAlign.center,
                        ),
                      )
                    : _files.isEmpty
                        ? Center(
                            child: Text(
                              'Архив пуст.\nЗакройте ТТ с кодами или нажмите «Обновить с FTP».',
                              style: AppText.text14
                                  .copyWith(color: AppColor.white),
                              textAlign: TextAlign.center,
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                              itemCount: _files.length,
                              separatorBuilder: (_, _) => const Gap(8),
                              itemBuilder: (context, index) {
                                final f = _files[index];
                                return Material(
                                  color: AppColor.blueFon2,
                                  borderRadius: AppDif.borderRadius10,
                                  child: InkWell(
                                    borderRadius: AppDif.borderRadius10,
                                    onTap: () => _openFile(f),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 12,
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.description_outlined,
                                            color: AppColor.white,
                                            size: 22,
                                          ),
                                          const Gap(12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  f.fileName,
                                                  style: AppText.text12
                                                      .copyWith(
                                                    color: AppColor.white,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                const Gap(4),
                                                Text(
                                                  '${f.dayFolder} · ${_fmt(f.modified)}',
                                                  style: AppText.text10
                                                      .copyWith(
                                                    color: AppColor.white
                                                        .withValues(
                                                            alpha: 0.75),
                                                  ),
                                                ),
                                                const Gap(4),
                                                Text(
                                                  f.ftpStatusLabel,
                                                  style: AppText.text10
                                                      .copyWith(
                                                    color: _ftpStatusColor(
                                                        f.ftpStatus),
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                if (f.ftpStatus ==
                                                        ExportFtpStatus
                                                            .failed &&
                                                    (f.ftpError ?? '')
                                                        .isNotEmpty)
                                                  Text(
                                                    f.ftpError!,
                                                    style: AppText.text10
                                                        .copyWith(
                                                      color: AppColor.redError,
                                                    ),
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                              ],
                                            ),
                                          ),
                                          Icon(
                                            _ftpStatusIcon(f.ftpStatus),
                                            color:
                                                _ftpStatusColor(f.ftpStatus),
                                            size: 22,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
          ),
          if (!_loading && _files.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: ButtonWide(
                text: _sharingZip
                    ? 'Сборка ZIP...'
                    : 'Поделиться всем архивом (ZIP)',
                iconPath: '',
                opaqueBackground: true,
                isEnable: !_sharingZip && !_restoring,
                onPressed: _shareAllZip,
              ),
            ),
        ],
      ),
    );
  }

  String _fmt(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.day)}.${two(dt.month)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  Color _ftpStatusColor(ExportFtpStatus status) {
    switch (status) {
      case ExportFtpStatus.success:
        return AppColor.green;
      case ExportFtpStatus.failed:
        return AppColor.redError;
      case ExportFtpStatus.pending:
        return AppColor.yellow;
    }
  }

  IconData _ftpStatusIcon(ExportFtpStatus status) {
    switch (status) {
      case ExportFtpStatus.success:
        return Icons.cloud_done;
      case ExportFtpStatus.failed:
        return Icons.cloud_off;
      case ExportFtpStatus.pending:
        return Icons.cloud_upload;
    }
  }
}

class _ExportFileDetailPage extends StatelessWidget {
  final String title;
  final String subtitle;
  final String body;
  final String path;
  final ExportFtpStatus ftpStatus;
  final String? ftpError;

  const _ExportFileDetailPage({
    required this.title,
    required this.subtitle,
    required this.body,
    required this.path,
    required this.ftpStatus,
    this.ftpError,
  });

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: body));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('JSON скопирован')),
    );
  }

  Future<void> _share(BuildContext context) async {
    await shareXFilesFromContext(
      context,
      files: [XFile(path, mimeType: 'application/json', name: title)],
      subject: 'ТД Время — $title',
      text: 'Выгрузка ТД Время ($subtitle)',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColor.blueFon,
      appBar: AppBars(
        title: title.length > 22 ? '${title.substring(0, 20)}…' : title,
        isBack: true,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    subtitle,
                    style: AppText.text12.copyWith(
                      color: AppColor.white.withValues(alpha: 0.8),
                    ),
                  ),
                  if (ftpStatus == ExportFtpStatus.failed &&
                      (ftpError ?? '').isNotEmpty) ...[
                    const Gap(6),
                    Text(
                      ftpError!,
                      style: AppText.text12.copyWith(color: AppColor.redError),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SelectableText(
                body,
                style: AppText.text12.copyWith(
                  color: AppColor.white,
                  fontFamily: 'monospace',
                  fontSize: 11,
                  height: 1.35,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              children: [
                ButtonWide(
                  text: 'Копировать',
                  iconPath: '',
                  opaqueBackground: true,
                  onPressed: () => _copy(context),
                ),
                const Gap(12),
                ButtonWide(
                  text: 'Поделиться файлом',
                  iconPath: '',
                  opaqueBackground: true,
                  onPressed: () => _share(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
