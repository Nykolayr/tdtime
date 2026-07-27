import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Общая форма диалогов приложения.
ShapeBorder get appAlertShape => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(25.0),
    );

/// Базовый AlertDialog в стиле приложения.
class AppAlertDialog extends StatelessWidget {
  final String title;
  final Widget content;
  final List<Widget> actions;
  final bool dark;
  final Color? titleColor;
  final MainAxisAlignment actionsAlignment;

  const AppAlertDialog({
    required this.title,
    required this.content,
    required this.actions,
    this.dark = false,
    this.titleColor,
    this.actionsAlignment = MainAxisAlignment.center,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedTitleColor = titleColor ??
        (dark ? AppColor.white : AppColor.blueFon);
    return AlertDialog(
      backgroundColor: dark ? AppColor.blueFon : null,
      shape: appAlertShape,
      alignment: Alignment.center,
      actionsAlignment: actionsAlignment,
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      title: Text(
        title,
        style: AppText.title18.copyWith(color: resolvedTitleColor),
        textAlign: TextAlign.center,
      ),
      content: content,
      actions: actions,
    );
  }
}

/// Подтверждение: Отмена / Подтвердить (или свои подписи).
class AlertSelf extends StatelessWidget {
  final String text;
  final String subText;
  final String cancelText;
  final String confirmText;
  final Color? titleColor;
  final bool onDarkBackground;

  const AlertSelf({
    required this.text,
    required this.subText,
    this.cancelText = 'Отмена',
    this.confirmText = 'Подтвердить',
    this.titleColor,
    this.onDarkBackground = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      title: text,
      titleColor: titleColor ?? AppColor.redPro,
      content: Text(
        subText,
        style: AppText.table12,
        textAlign: TextAlign.center,
      ),
      actions: [
        AppAlertButtonRow(
          cancelText: cancelText,
          confirmText: confirmText,
          onDarkBackground: onDarkBackground,
          onCancel: () => Navigator.of(context).pop(false),
          onConfirm: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

/// Алерт для ошибок
Future<void> showErrorAlert(
  BuildContext context,
  String errorMessage, {
  String buttonText = 'ОК',
  VoidCallback? onOk,
}) async {
  return showAppInfoAlert(
    context,
    title: 'Внимание!',
    message: errorMessage,
    buttonText: buttonText,
    titleColor: AppColor.redPro,
    onOk: onOk,
  );
}

/// Информационный алерт (одна кнопка).
Future<void> showAppInfoAlert(
  BuildContext context, {
  required String title,
  required String message,
  String buttonText = 'Понятно',
  Color? titleColor,
  bool barrierDismissible = true,
  VoidCallback? onOk,
  String iconPath = '',
  bool onDarkBackground = false,
}) async {
  return showDialog<void>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (BuildContext context) {
      return AppAlertDialog(
        title: title,
        titleColor: titleColor ?? AppColor.blueFon,
        dark: onDarkBackground,
        content: Text(
          message,
          style: AppText.table12,
          textAlign: TextAlign.center,
        ),
        actions: [
          ButtonDialogAction(
            text: buttonText,
            iconPath: iconPath,
            onDarkBackground: onDarkBackground,
            onPressed: () {
              Navigator.of(context).pop();
              if (onOk != null) onOk();
            },
          ),
        ],
      );
    },
  );
}

/// Подтверждение (две кнопки).
Future<bool> showAppConfirmAlert(
  BuildContext context, {
  required String title,
  required String message,
  String cancelText = 'Отмена',
  String confirmText = 'Подтвердить',
  Color? titleColor,
  bool barrierDismissible = true,
  bool onDarkBackground = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (BuildContext context) {
      return AlertSelf(
        text: title,
        subText: message,
        cancelText: cancelText,
        confirmText: confirmText,
        titleColor: titleColor ?? AppColor.redPro,
        onDarkBackground: onDarkBackground,
      );
    },
  );
  return result == true;
}

/// Диалог с произвольным контентом и кнопкой закрытия.
Future<void> showAppContentAlert(
  BuildContext context, {
  required String title,
  required Widget content,
  String buttonText = 'Закрыть',
  Color? titleColor,
  bool dark = false,
  bool barrierDismissible = true,
  List<Widget>? actions,
  String iconPath = 'assets/svg/exit.svg',
}) async {
  return showDialog<void>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (BuildContext context) {
      return AppAlertDialog(
        title: title,
        titleColor: titleColor,
        dark: dark,
        content: content,
        actions: actions ??
            [
              ButtonDialogAction(
                text: buttonText,
                iconPath: iconPath,
                onDarkBackground: dark,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
      );
    },
  );
}

/// Подтверждение старта сессии на торговой точке.
Future<bool> showTtStartConfirmation(
  BuildContext context, {
  required String ttId,
  String? ttName,
  String? address,
}) async {
  final lines = <String>[
    if (ttName != null && ttName.isNotEmpty) ttName,
    ttId,
    if (address != null && address.isNotEmpty) address,
  ];
  return showAppConfirmAlert(
    context,
    title: 'Начать работу?',
    message: lines.join('\n'),
    confirmText: 'Подтвердить',
  );
}

/// Для показа кастомного содержимого с Отмена / Сохранить.
Future<void> showModalContent(BuildContext context, String text, Widget child,
    Function() cansel, Function() save,
    {String butText = 'Сохранить'}) async {
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) {
      return AppAlertDialog(
        title: text,
        titleColor: AppColor.blueFon,
        content: child,
        actions: [
          AppAlertButtonRow(
            cancelText: 'Отмена',
            confirmText: butText,
            onCancel: cansel,
            onConfirm: save,
          ),
        ],
      );
    },
  );
}

/// Алерт для выхода из профиля
Future<bool?> showExitProfileAlert(BuildContext context) async {
  final ok = await showAppConfirmAlert(
    context,
    title: 'Внимание!',
    message: 'Вы уверены, что хотите выйти из профиля?',
  );
  return ok;
}

/// Алерт для ошибок api
void showErrorDialog(String errorMessage) async {
  final ctx = Get.context;
  if (ctx == null) return;
  await showAppInfoAlert(
    ctx,
    title: 'Ошибка при работе с сервером',
    message: errorMessage,
    buttonText: 'OK',
    titleColor: AppColor.redPro,
  );
}

/// Алерт для сообщения с кастомным виджетом
Future<void> showInfo(BuildContext context, String title,
    {required Widget content}) async {
  await showAppContentAlert(
    context,
    title: title,
    content: content,
  );
}
