import 'package:flutter/material.dart';
import 'package:gap/gap.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:tdtime/domain/models/port_matrix_device.dart';
import 'package:tdtime/domain/repository/port_matrix_repository.dart';
import 'package:tdtime/domain/repository/ftp_config_repository.dart';
import 'package:tdtime/domain/repository/user_repository.dart';
import 'package:tdtime/presentation/screens/main/edit_user_page.dart';
import 'package:tdtime/presentation/screens/main/export_archive_page.dart';
import 'package:tdtime/presentation/screens/main/ftp_upload_history_page.dart';
import 'package:tdtime/presentation/screens/main/bloc/main_bloc.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/app_bar.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';
import 'package:tdtime/presentation/widgets/port_matrix_device_sheet.dart';
import 'package:tdtime/presentation/widgets/ftp_sheets.dart';
import 'package:tdtime/presentation/widgets/row_with_filepath.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => SettingsPageState();
}

class SettingsPageState extends State<SettingsPage> {
  final UserRepository repo = Get.find<UserRepository>();
  final MainBloc mainBloc = Get.find<MainBloc>();
  final PortMatrixRepository portMatrixRepository =
      Get.find<PortMatrixRepository>();

  String _ftpDisplayHost = '';
  PortMatrixDevice? _selectedPortMatrixDevice;
  String _userSummary = '';

  Future<void> _loadFtpDisplayHost() async {
    final h = await Get.find<FtpConfigRepository>().getDisplayHost();
    if (!mounted) return;
    setState(() => _ftpDisplayHost = h);
  }

  Future<void> _loadPortMatrixDevice() async {
    final device = await portMatrixRepository.loadDefaultDevice();
    if (!mounted) return;
    setState(() => _selectedPortMatrixDevice = device);
  }

  void _refreshUserSummary() {
    final u = repo.user;
    setState(() {
      _userSummary = [
        '${u.family} ${u.name} ${u.patron}'.trim(),
        if (u.id.isNotEmpty) 'ID: ${u.id}',
      ].where((s) => s.isNotEmpty).join('\n');
    });
  }

  Future<void> _openEditUser() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const EditUserPage(),
      ),
    );
    if (!mounted) return;
    _refreshUserSummary();
  }

  Future<void> _selectPortMatrixDevice() async {
    final selected = await showPortMatrixDeviceSheet(
      context: context,
      repository: portMatrixRepository,
    );
    if (selected == null) return;
    await portMatrixRepository.saveDefaultDevice(selected);
    if (!mounted) return;
    setState(() => _selectedPortMatrixDevice = selected);
  }

  Future<void> _disconnectPortMatrixDevice() async {
    await portMatrixRepository.disconnectAndClearDefault();
    if (!mounted) return;
    setState(() => _selectedPortMatrixDevice = null);
  }

  @override
  void initState() {
    super.initState();
    _refreshUserSummary();
    _loadFtpDisplayHost();
    _loadPortMatrixDevice();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      extendBodyBehindAppBar: true,
      backgroundColor: AppColor.blueFon,
      appBar: const AppBars(
        title: 'Настройки',
        isBack: false,
        isLeft: true,
      ),
      body: Container(
        height: MediaQuery.of(context).size.height - 80,
        width: MediaQuery.of(context).size.width,
        color: AppColor.blueFon,
        padding: const EdgeInsets.only(
          left: 25,
          right: 25,
          top: 100,
          bottom: 15,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              const Text(
                'Будьте бдительны при заполнении данных! В случае, если у вас возникли проблемы при эксплуатации данного приложения —пожалуйста, уведомите об этом старшего сотрудника, для скорейшего устранения выявляенных проблем.',
                style: AppText.text10,
              ),
              const Gap(15),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColor.blueFon2,
                  borderRadius: AppDif.borderRadius10,
                  border:
                      Border.all(color: AppColor.white.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Пользователь',
                      style: AppText.medium14.copyWith(color: AppColor.white),
                    ),
                    const Gap(6),
                    Text(
                      _userSummary.isEmpty ? '—' : _userSummary,
                      style: AppText.text12.copyWith(color: AppColor.white),
                    ),
                    const Gap(10),
                    ButtonWide(
                      text: 'Редактировать пользователя',
                      iconPath: 'assets/svg/edit.svg',
                      onPressed: _openEditUser,
                    ),
                  ],
                ),
              ),
              const Gap(15),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColor.blueFon2,
                  borderRadius: AppDif.borderRadius10,
                  border:
                      Border.all(color: AppColor.white.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'FTP-сервер',
                      style: AppText.medium14.copyWith(color: AppColor.white),
                    ),
                    const Gap(6),
                    Text(
                      _ftpDisplayHost.isEmpty ? '…' : _ftpDisplayHost,
                      style: AppText.text12.copyWith(color: AppColor.white),
                    ),
                    const Gap(10),
                    ButtonWide(
                      text: 'Изменить параметры FTP',
                      iconPath: 'assets/svg/edit.svg',
                      onPressed: () async {
                        await showFtpSettingsSheet(context);
                        await _loadFtpDisplayHost();
                      },
                    ),
                    const Gap(10),
                    ButtonWide(
                      text: 'История выгрузок',
                      iconPath: 'assets/svg/reader.svg',
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const FtpUploadHistoryPage(),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const Gap(15),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColor.blueFon2,
                  borderRadius: AppDif.borderRadius10,
                  border:
                      Border.all(color: AppColor.white.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Архив выгрузок',
                      style: AppText.medium14.copyWith(color: AppColor.white),
                    ),
                    const Gap(6),
                    Text(
                      'JSON за 7 дней: просмотр, копирование, отправка. '
                      'Можно обновить с FTP.',
                      style: AppText.text12.copyWith(color: AppColor.white),
                    ),
                    const Gap(10),
                    ButtonWide(
                      text: 'Открыть архив',
                      iconPath: 'assets/svg/reader.svg',
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ExportArchivePage(),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const Gap(15),
              RowWithFilePath(mainBloc: mainBloc),
              const Gap(12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColor.blueFon2,
                  borderRadius: AppDif.borderRadius10,
                  border:
                      Border.all(color: AppColor.white.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Устройство для считывания',
                      style: AppText.medium14.copyWith(color: AppColor.white),
                    ),
                    const Gap(6),
                    Text(
                      _selectedPortMatrixDevice == null
                          ? 'Не выбрано'
                          : '${_selectedPortMatrixDevice!.name}\n${_selectedPortMatrixDevice!.address}',
                      style: AppText.text12.copyWith(color: AppColor.white),
                    ),
                    const Gap(10),
                    ButtonWide(
                      text: _selectedPortMatrixDevice == null
                          ? 'Добавить устройство'
                          : 'Изменить устройство',
                      iconPath: 'assets/svg/reader.svg',
                      onPressed: _selectPortMatrixDevice,
                    ),
                    if (_selectedPortMatrixDevice != null) ...[
                      const Gap(8),
                      ButtonWide(
                        text: 'Отключить устройство',
                        iconPath: 'assets/svg/exit.svg',
                        onPressed: _disconnectPortMatrixDevice,
                      ),
                    ],
                  ],
                ),
              ),
              const Gap(24),
              ButtonWide(
                text: 'Выйти из приложения',
                iconPath: 'assets/svg/exit.svg',
                onPressed: () {
                  mainBloc.add(ExitUserEvent());
                  context.go('/splash');
                },
              ),
              const Gap(20),
              ButtonWide(
                text: 'Удалить аккаунт',
                iconPath: 'assets/svg/trash.svg',
                onPressed: () {
                  mainBloc.add(ExitUserEvent());
                  context.go('/splash');
                },
              ),
              const Gap(35),
            ],
          ),
        ),
      ),
    );
  }
}
