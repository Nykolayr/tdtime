import 'package:flutter/material.dart';
import 'package:gap/gap.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';

class FreeModeProgressWidget extends StatelessWidget {
  final int completedTT;
  final int unsentTT;
  final int codesTotal;
  final int codesPending;
  final int openTT;
  final VoidCallback onViewHistory;
  final VoidCallback? onUploadAll;
  final bool isDayClosed;

  const FreeModeProgressWidget({
    super.key,
    required this.completedTT,
    required this.unsentTT,
    this.codesTotal = 0,
    this.codesPending = 0,
    this.openTT = 0,
    required this.onViewHistory,
    this.onUploadAll,
    this.isDayClosed = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDayClosed
            ? AppColor.green.withValues(alpha: 0.2)
            : AppColor.blueFon2,
        borderRadius: AppDif.borderRadius10,
        border: Border.all(
          color: isDayClosed
              ? AppColor.green
              : AppColor.white.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isDayClosed ? Icons.check_circle : Icons.schedule,
                color: isDayClosed ? AppColor.green : AppColor.yellow,
                size: 16,
              ),
              const Gap(8),
              Text(
                isDayClosed ? 'День завершен' : 'Прогресс дня',
                style: AppText.medium12.copyWith(
                  color: isDayClosed ? AppColor.green : AppColor.white,
                ),
              ),
            ],
          ),
          const Gap(8),
          Text(
            'Обработано: $completedTT торговых точек',
            style: AppText.text12.copyWith(color: AppColor.white),
          ),
          const Gap(4),
          Text(
            'Кодов сохранено: $codesTotal'
            '${codesPending > 0 ? ' (неотпр.: $codesPending)' : ''}',
            style: AppText.text12.copyWith(color: AppColor.white),
          ),
          if (unsentTT > 0) ...[
            const Gap(4),
            Text(
              'Неотправлено ТТ: $unsentTT',
              style: AppText.text12.copyWith(color: Colors.red),
            ),
          ],
          if (openTT > 0) ...[
            const Gap(4),
            Text(
              'Незавершённых посещений: $openTT — '
              'их коды не отправятся',
              style: AppText.text12.copyWith(color: Colors.red),
            ),
          ],
          const Gap(12),
          SizedBox(
            width: double.infinity,
            child: ButtonWide(
              text: 'Просмотр посещений',
              iconPath: 'assets/svg/reader.svg',
              onPressed: onViewHistory,
            ),
          ),
          if (unsentTT > 0 && onUploadAll != null) ...[
            const Gap(8),
            SizedBox(
              width: double.infinity,
              child: ButtonWide(
                text: 'Отправить все',
                iconPath: 'assets/svg/start.svg',
                onPressed: onUploadAll!,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
