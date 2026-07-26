import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:get/get.dart';
import 'package:tdtime/domain/models/hystory_sessions.dart';
import 'package:tdtime/domain/repository/user_repository.dart';
import 'package:tdtime/presentation/screens/main/bloc/main_bloc.dart';
import 'package:tdtime/presentation/screens/main/widget.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/app_bar.dart';
import 'package:tdtime/presentation/widgets/buttons.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  MainBloc bloc = Get.find<MainBloc>();

  @override
  void initState() {
    super.initState();
    bloc.add(LoadUnsentSessionsEvent());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      backgroundColor: AppColor.blueFon,
      appBar: const AppBars(
        title: 'ТТ которые уже посетили',
        isBack: true,
        isLeft: true,
      ),
      body: BlocBuilder<MainBloc, MainState>(
        bloc: bloc,
        buildWhen: (previous, current) {
          return previous.unsentSessions != current.unsentSessions ||
              previous.hasUnsentSessions != current.hasUnsentSessions ||
              previous.dayHystorySession != current.dayHystorySession ||
              previous.isLoading != current.isLoading ||
              previous.error != current.error;
        },
        builder: (context, state) {
          final status = Get.find<UserRepository>().getTodayUploadStatus();
          final codesTotal = status['codesTotal'] as int? ?? 0;
          final codesPending = status['codesPending'] as int? ?? 0;

          return Container(
            height: MediaQuery.of(context).size.height,
            width: MediaQuery.of(context).size.width,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 0, bottom: 100),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Кодов за день: $codesTotal'
                        '${codesPending > 0 ? ' · неотправлено кодов: $codesPending' : ''}',
                        style: AppText.text12.copyWith(color: AppColor.white),
                      ),
                      const SizedBox(height: 12),
                      Expanded(child: _buildSessionsList(state)),
                    ],
                  ),
                ),
                _buildUploadButton(state),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildSessionsList(MainState state) {
    if (state.dayHystorySession.listSessions.isEmpty) {
      return const Center(
        child: Text(
          'Нет посещений',
          style: AppText.medium14,
        ),
      );
    }

    return ListView.builder(
      itemCount: state.dayHystorySession.listSessions.length,
      itemBuilder: (context, index) {
        final session = state.dayHystorySession.listSessions[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: ItemSession(
            item: session,
            onResend: session.state == StateSession.close &&
                    session.hasScannedCodes
                ? () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Повторная выгрузка'),
                        content: Text(
                          'Сформировать файл для ТТ ${session.id} и '
                          'отправить на FTP?\n'
                          'Если файл уже есть — будет перезаписан.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Отмена'),
                          ),
                          ElevatedButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Выгрузить'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      bloc.add(ResendSessionEvent(session: session));
                    }
                  }
                : null,
          ),
        );
      },
    );
  }

  Widget _buildUploadButton(MainState state) {
    int totalUnsent = 0;
    for (var sessions in state.unsentSessions.values) {
      totalUnsent += sessions.length;
    }

    Logger.i(
        '_buildUploadButton: totalUnsent = $totalUnsent, hasUnsentSessions = ${state.hasUnsentSessions}');

    if (totalUnsent == 0) return const SizedBox.shrink();

    return Positioned(
      bottom: 20,
      left: 0,
      right: 0,
      child: ButtonWide(
        text: 'Отправить все',
        iconPath: 'assets/svg/start.svg',
        onPressed: () async {
          bool? shouldUpload = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Отправка сессий'),
              content: const Text(
                  'Вы уверены, что хотите отправить все неотправленные сессии?'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Отмена'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Отправить'),
                ),
              ],
            ),
          );

          if (shouldUpload == true) {
            bloc.add(ForceUploadAllSessionsEvent());
          }
        },
      ),
    );
  }
}
