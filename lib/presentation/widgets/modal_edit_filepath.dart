import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:gap/gap.dart';

import 'package:tdtime/presentation/screens/main/bloc/main_bloc.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/alerts.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';
import 'package:tdtime/presentation/widgets/text_field2.dart';

class EditFileNameModal extends StatefulWidget {
  final String initialName;
  final void Function(String) onCheck;
  final MainBloc mainBloc;

  const EditFileNameModal({
    super.key,
    required this.initialName,
    required this.onCheck,
    required this.mainBloc,
  });

  @override
  State<EditFileNameModal> createState() => _EditFileNameModalState();
}

class _EditFileNameModalState extends State<EditFileNameModal> {
  late TextEditingController controller;

  @override
  void initState() {
    super.initState();
    controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MainBloc, MainState>(
        bloc: widget.mainBloc,
        buildWhen: (previous, current) {
          Logger.i('buildWhen ${previous.isFileExist} ${current.isFileExist}');
          if (previous.isFileExist != current.isFileExist &&
              current.isFileExist) {
            Navigator.of(context).pop();
          }
          return true;
        },
        builder: (context, state) {
          return AppAlertDialog(
            title: 'Изменить имя файла',
            dark: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                BestFormField(
                  iconPath: 'assets/svg/reader.svg',
                  hint: 'Имя файла (без .json)',
                  controller: controller,
                  validator: (_) => null,
                  isCapitalization: false,
                ),
                const Gap(10),
                if (!state.isFileExist)
                  Text(
                    'Файла не существует',
                    style: AppText.medium12.copyWith(color: AppColor.redError),
                  ),
                if (state.isFileExist)
                  Text(
                    'Файл существует',
                    style: AppText.medium12.copyWith(color: AppColor.green),
                  ),
              ],
            ),
            actions: [
              AppAlertButtonRow(
                cancelText: 'Закрыть',
                confirmText: state.isLoading ? '...' : 'Проверить',
                onDarkBackground: true,
                onCancel: () => Navigator.of(context).pop(),
                onConfirm: () {
                  if (controller.text.isNotEmpty && !state.isLoading) {
                    widget.onCheck(controller.text);
                  }
                },
              ),
            ],
          );
        });
  }
}
