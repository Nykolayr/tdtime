import 'package:flutter/material.dart';
import 'package:gap/gap.dart';
import 'package:get/get.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tdtime/common/utils.dart';
import 'package:tdtime/domain/repository/user_repository.dart';
import 'package:tdtime/presentation/screens/auth/bloc/auth_bloc.dart';
import 'package:tdtime/presentation/screens/scan/qr_code_scan.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/app_bar.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';
import 'package:tdtime/presentation/widgets/text_field2.dart';

/// Редактирование профиля агента (ФИО + ID).
class EditUserPage extends StatefulWidget {
  const EditUserPage({super.key});

  @override
  State<EditUserPage> createState() => _EditUserPageState();
}

class _EditUserPageState extends State<EditUserPage> {
  final _repo = Get.find<UserRepository>();
  final _authBloc = Get.find<AuthBloc>();
  final _formKey = GlobalKey<FormState>();

  final _nameController = TextEditingController();
  final _familyController = TextEditingController();
  final _patronController = TextEditingController();
  final _idController = TextEditingController();

  late String _initialName;
  late String _initialFamily;
  late String _initialPatron;
  late String _initialId;

  String _scanError = '';
  bool _saving = false;

  bool get _isDirty =>
      _nameController.text.trim() != _initialName ||
      _familyController.text.trim() != _initialFamily ||
      _patronController.text.trim() != _initialPatron ||
      _idController.text.trim() != _initialId;

  @override
  void initState() {
    super.initState();
    final u = _repo.user;
    _initialName = u.name;
    _initialFamily = u.family;
    _initialPatron = u.patron;
    _initialId = u.id;
    _nameController.text = u.name;
    _familyController.text = u.family;
    _patronController.text = u.patron;
    _idController.text = u.id;

    for (final c in [
      _nameController,
      _familyController,
      _patronController,
      _idController,
    ]) {
      c.addListener(_onChanged);
    }
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final c in [
      _nameController,
      _familyController,
      _patronController,
      _idController,
    ]) {
      c.removeListener(_onChanged);
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _scanFio() async {
    Barcode? result;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ScanScreen(
          onScan: (Barcode scanResult) {
            result = scanResult;
          },
        ),
      ),
    );
    if (!mounted) return;

    final raw = result?.rawValue;
    if (raw == null) {
      setState(() => _scanError = 'Ошибка сканирования');
    } else {
      final fio = raw.trim().split(RegExp(r'\s+'));
      if (fio.length != 3) {
        setState(() =>
            _scanError = 'Отсканированные данные не соответствуют формату');
      } else {
        setState(() {
          _scanError = '';
          _familyController.text = fio[0];
          _nameController.text = fio[1];
          _patronController.text = fio[2];
        });
      }
    }

    await Future.delayed(const Duration(seconds: 5));
    if (mounted) setState(() => _scanError = '');
  }

  Future<void> _save() async {
    if (!_isDirty || _saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _saving = true);
    _authBloc.add(AuthUserEvent(
      name: _nameController.text.trim(),
      family: _familyController.text.trim(),
      patron: _patronController.text.trim(),
      id: _idController.text.trim(),
    ));

    // Даём блоку обработать событие и локально зафиксировать «сохранённые» значения.
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;

    setState(() {
      _initialName = _nameController.text.trim();
      _initialFamily = _familyController.text.trim();
      _initialPatron = _patronController.text.trim();
      _initialId = _idController.text.trim();
      _saving = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Данные пользователя сохранены'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSave = _isDirty && !_saving;

    return Scaffold(
      backgroundColor: AppColor.blueFon,
      appBar: const AppBars(
        title: 'Пользователь',
        isBack: true,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(25, 16, 25, 32),
          children: [
            Text(
              'Измените ФИО или ID агента. Кнопка «Сохранить» '
              'активна только после изменений.',
              style: AppText.text12.copyWith(
                color: AppColor.white.withValues(alpha: 0.9),
              ),
            ),
            const Gap(16),
            BestFormField(
              iconPath: 'assets/svg/account.svg',
              hint: 'Фамилия',
              controller: _familyController,
              validator: (value) =>
                  Utils.validateNotEmpty(value, 'Укажите Фамилию'),
              keyboardType: TextInputType.name,
            ),
            BestFormField(
              iconPath: 'assets/svg/account.svg',
              hint: 'Имя',
              controller: _nameController,
              validator: (value) =>
                  Utils.validateNotEmpty(value, 'Укажите имя'),
              keyboardType: TextInputType.name,
            ),
            BestFormField(
              iconPath: 'assets/svg/account.svg',
              hint: 'Отчество',
              controller: _patronController,
              validator: (value) =>
                  Utils.validateNotEmpty(value, 'Укажите отчество'),
              keyboardType: TextInputType.name,
            ),
            BestFormField(
              iconPath: 'assets/svg/account.svg',
              hint: 'ID агента',
              controller: _idController,
              validator: (value) =>
                  Utils.validateNotEmpty(value, 'Укажите ID агента'),
              keyboardType: TextInputType.name,
              isCapitalization: false,
            ),
            if (_scanError.isNotEmpty) ...[
              const Gap(8),
              Text(
                _scanError,
                style: AppText.medium14.copyWith(color: AppColor.redError),
                textAlign: TextAlign.center,
              ),
            ],
            const Gap(16),
            ButtonWide(
              text: 'Сканировать данные',
              iconPath: 'assets/svg/reader.svg',
              opaqueBackground: true,
              onPressed: _scanFio,
            ),
            const Gap(12),
            ButtonWide(
              text: _saving ? 'Сохранение...' : 'Сохранить данные',
              iconPath: 'assets/svg/edit.svg',
              opaqueBackground: true,
              isEnable: canSave,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}
