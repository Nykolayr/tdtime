import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:tdtime/domain/models/hystory_sessions.dart';
import 'package:tdtime/domain/models/market_center.dart';
import 'package:tdtime/domain/models/session.dart';
import 'package:tdtime/domain/models/week_routers.dart';
import 'package:tdtime/domain/repository/routers_repository.dart';
import 'package:tdtime/domain/repository/user_repository.dart';

part 'main_event.dart';
part 'main_state.dart';

class MainBloc extends Bloc<MainEvent, MainState> {
  MainBloc() : super(MainState.initial()) {
    on<BeginSessinonEvent>(_onBeginSessinonEvent);
    on<AddMatrixEvent>(_onAddMatrixEvent);
    on<UpdateMatrixCodeEvent>(_onUpdateMatrixCodeEvent);
    on<DeleteMatrixCodeEvent>(_onDeleteMatrixCodeEvent);
    on<ClosedayEvent>(_onClosedayEvent);
    on<CloseSessionEvent>(_onCloseSessionEvent);
    on<ExitUserEvent>(_onExitUserEvent);
    on<UpdateSessionIdEvent>(_onUpdateSessionIdEvent);
    on<UndoMatrixEvent>(_onUndoMatrixEvent);
    on<DeleteMatrixEvent>(_onDeleteMatrixEvent);
    on<LoadRoutersEvent>(_onLoadRoutersEvent);
    on<UpdateWeekRoutersEvent>(_onUpdateWeekRoutersEvent);
    on<SelectDayEvent>(_onSelectDayEvent);
    on<SelectMarketCenterEvent>(_onSelectMarketCenterEvent);
    on<ShowErrorEvent>(_onShowErrorEvent);
    on<LoadMarketCentersEvent>(_onLoadMarketCentersEvent);
    on<ResetErrorEvent>(_onResetErrorEvent);
    on<NewFileEvent>(_onNewFileEvent);
    on<ForceUploadAllSessionsEvent>(_onForceUploadAllSessionsEvent);
    on<LoadUnsentSessionsEvent>(_onLoadUnsentSessionsEvent);
    on<UploadSessionsForDayEvent>(_onUploadSessionsForDayEvent);
    on<RestoreUnfinishedDayEvent>(_onRestoreUnfinishedDayEvent);
    on<GetDayProgressEvent>(_onGetDayProgressEvent);
    on<StartNewDayEvent>(_onStartNewDayEvent);
    on<CheckFirstLoginEvent>(_onCheckFirstLoginEvent);
    on<SetFreeModeEvent>(_onSetFreeModeEvent);
    on<ResendSessionEvent>(_onResendSessionEvent);
  }

  /// новый файл
  Future<void> _onNewFileEvent(
    NewFileEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(
      state.copyWith(isFileExist: event.isFileExist, filePath: event.fileName),
    );
  }

  /// сброс ошибки
  Future<void> _onResetErrorEvent(
    ResetErrorEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(state.copyWith(errorShowMessage: ''));
  }

  /// загрузка списка ТЦ
  Future<void> _onLoadMarketCentersEvent(
    LoadMarketCentersEvent event,
    Emitter<MainState> emit,
  ) async {
    RoutersRepository repo = Get.find<RoutersRepository>();
    emit(state.copyWith(isLoading: true, isFileExist: false));
    String answer = await repo.loadFromFtpTT(event.fileName);
    emit(state.copyWith(isLoading: false));
    Logger.e('answer: $answer');
    if (answer.isEmpty) {
      emit(
        state.copyWith(
          isFileExist: repo.isFileExist,
          filePath: Get.find<UserRepository>().user.filePath,
          marketCenters: repo.marketCenters,
          todayRouters: repo.todayRouters,
          selectedMarketCenter: repo.todayRouters.isNotEmpty
              ? repo.todayRouters.first
              : MarketCenter.init(),
          errorShowMessage: '',
        ),
      );
    } else {
      emit(
        state.copyWith(
          error: answer,
          isFileExist: false,
          filePath: event.fileName,
          errorShowMessage: '', // УБРАНО: Сообщение о несуществующем файле
        ),
      );
      await Future.delayed(const Duration(seconds: 8));
      emit(state.copyWith(error: ''));
    }
  }

  /// показ ошибки
  Future<void> _onShowErrorEvent(
    ShowErrorEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(state.copyWith(errorShowMessage: event.error));
  }

  /// выбор торговой точки в списке торговых точек
  Future<void> _onSelectMarketCenterEvent(
    SelectMarketCenterEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(state.copyWith(selectedMarketCenter: event.marketCenter));
  }

  /// выбор дня недели
  Future<void> _onSelectDayEvent(
    SelectDayEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(state.copyWith(weekDay: event.day, isLoading: true));

    Get.find<RoutersRepository>().selectDay(event.day);

    // Сохраняем выбранный день как последний открытый
    await Get.find<RoutersRepository>().saveLastOpenedWeekDay(event.day);

    // Обновляем прогресс дня для нового маршрута
    RoutersRepository routersRepo = Get.find<RoutersRepository>();
    UserRepository userRepo = Get.find<UserRepository>();

    // Сбрасываем текущий день и начинаем новый для выбранного дня
    await userRepo.addNewRouteDay();

    final todayRouters = Get.find<RoutersRepository>().todayRouters;

    Map<String, dynamic> progress = routersRepo.getDayProgress();
    Map<String, dynamic> unsentSessions = userRepo.getAllUnsentSessions();

    // Рассчитываем новые значения прогресса
    int totalTT = todayRouters.length;

    // Считаем завершенные ТТ для текущего дня
    // (история не разделена по дням недели, только по датам)
    Set<String> processedTTs = userRepo.lastDay.listSessions
        .map((session) => session.id)
        .toSet();
    int completedTT = processedTTs.length;

    int unsentTT = unsentSessions['hasUnsent'] as bool
        ? (unsentSessions['unsentByDay'] as Map<String, List<SessionScan>>)
              .values
              .expand((list) => list)
              .length
        : 0;
    bool isTotalDay = completedTT >= totalTT;

    emit(
      state.copyWith(
        isLoading: false,
        todayRouters: todayRouters,
        selectedMarketCenter: todayRouters.isNotEmpty
            ? todayRouters.first
            : MarketCenter.init(),
        shouldShowDaySelection:
            true, // ОСТАВЛЯЕМ выбор дня - он исчезнет только после начала работы
        isFirstLogin: false, // Больше не первый вход
        dayProgress: progress,
        unsentSessions:
            unsentSessions['unsentByDay'] as Map<String, List<SessionScan>>,
        hasUnsentSessions: unsentSessions['hasUnsent'] as bool,
        totalTT: totalTT,
        completedTT: completedTT,
        unsentTT: unsentTT,
        isTotalDay: isTotalDay,
      ),
    );
  }

  /// загрузка данных из RoutersRepository
  Future<void> _onLoadRoutersEvent(
    LoadRoutersEvent event,
    Emitter<MainState> emit,
  ) async {
    RoutersRepository repo = Get.find<RoutersRepository>();
    UserRepository userRepo = Get.find<UserRepository>();

    // Устанавливаем totalTT при загрузке маршрутов
    int totalTT = repo.todayRouters.length;

    // Рассчитываем completedTT из существующих сессий
    int completedTT = userRepo.hystorySessions.isNotEmpty
        ? userRepo.hystorySessions.last.listSessions.length
        : 0;

    // Неотправленные считаем по ВСЕМ дням — кнопка «Отправить все»
    // не должна прятаться, если недогруженные сессии во вчерашнем дне.
    Map<String, dynamic> unsentSessions = userRepo.getAllUnsentSessions();
    int unsentTT = unsentSessions['totalUnsent'] as int? ?? 0;

    // Проверяем, все ли ТТ обработаны
    bool isTotalDay = completedTT >= totalTT;

    emit(
      state.copyWith(
        marketCenters: repo.marketCenters,
        todayRouters: repo.todayRouters,
        selectedMarketCenter: repo.todayRouters.isNotEmpty
            ? repo.todayRouters.first
            : MarketCenter.init(),
        totalTT: totalTT,
        completedTT: completedTT,
        unsentTT: unsentTT,
        unsentSessions:
            unsentSessions['unsentByDay'] as Map<String, List<SessionScan>>,
        hasUnsentSessions: unsentSessions['hasUnsent'] as bool,
        isTotalDay: isTotalDay,
        isFree: repo.todayRouters.isEmpty,
      ),
    );

    // Проверяем первый вход после загрузки данных
    add(CheckFirstLoginEvent());
  }

  /// обновление списка маршрутов
  Future<void> _onUpdateWeekRoutersEvent(
    UpdateWeekRoutersEvent event,
    Emitter<MainState> emit,
  ) async {
    List<MarketCenter> todayRouters = Get.find<RoutersRepository>()
        .getMarketCentersForDay(day: event.day);
    emit(state.copyWith(todayRouters: todayRouters));
  }

  /// удаление сессии
  Future<void> _onDeleteMatrixEvent(
    DeleteMatrixEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    UserRepository repo = Get.find<UserRepository>();
    await repo.deleteMatrix(id: event.id);
    emit(
      state.copyWith(
        isLoading: false,
        dayHystorySession: repo.lastDay,
        curSession: repo.lastDay.listSessions.last,
      ),
    );
  }

  /// отмена сканирования
  Future<void> _onUndoMatrixEvent(
    UndoMatrixEvent event,
    Emitter<MainState> emit,
  ) async {
    UserRepository repo = Get.find<UserRepository>();
    await repo.undoMatrix();
    emit(
      state.copyWith(
        dayHystorySession: repo.lastDay,
        curSession: repo.lastDay.listSessions.last,
      ),
    );
  }

  /// обновление ID сессии
  Future<void> _onUpdateSessionIdEvent(
    UpdateSessionIdEvent event,
    Emitter<MainState> emit,
  ) async {
    UserRepository repo = Get.find<UserRepository>();
    String answer = await repo.updateSessionId(
      oldId: event.oldId,
      newId: event.newId,
    );
    if (answer.isNotEmpty) {
      emit(state.copyWith(error: answer));
      await Future.delayed(const Duration(seconds: 6));
      emit(state.copyWith(error: ''));
    } else {
      await Future.delayed(const Duration(milliseconds: 300));

      // Находим индекс сессии, которую обновляем
      final sessionIndex = repo.lastDay.listSessions.indexWhere(
        (session) => session.id == event.newId,
      );

      if (sessionIndex != -1) {
        // Создаем новый список сессий с обновленной сессией
        final updatedSessions = List<SessionScan>.from(
          repo.lastDay.listSessions,
        );

        emit(
          state.copyWith(
            dayHystorySession: HystorySessions(
              listSessions: updatedSessions,
              time: repo.lastDay.time,
              state: repo.lastDay.state,
              driftDayRowId: repo.lastDay.driftDayRowId,
            ),
            curSession: updatedSessions[sessionIndex],
          ),
        );
      }
    }
  }

  /// выход из приложения
  Future<void> _onExitUserEvent(
    ExitUserEvent event,
    Emitter<MainState> emit,
  ) async {
    UserRepository repo = Get.find<UserRepository>();
    await repo.clearUser();
    emit(
      state.copyWith(
        dayHystorySession: repo.lastDay,
        curSession: SessionScan.init(),
      ),
    );
  }

  /// начало сессии
  Future<void> _onBeginSessinonEvent(
    BeginSessinonEvent event,
    Emitter<MainState> emit,
  ) async {
    UserRepository repoUser = Get.find<UserRepository>();
    RoutersRepository repoRouters = Get.find<RoutersRepository>();
    String answer = await repoUser.addHystorySessions(
      id: event.id,
      sessionId: event.sessionId,
      position: event.position,
    );
    if (answer.isNotEmpty) {
      // Сообщаем и в свободном режиме: иначе пользователь думает, что открыл новую ТТ.
      emit(state.copyWith(error: answer));
      await Future.delayed(const Duration(seconds: 6));
      emit(state.copyWith(error: ''));
    } else {
      if (!state.isFree) {
        final mc = event.marketCenter;
        if (mc != null && mc.id.isNotEmpty) {
          repoRouters.removeMarketCenterById(mc.id);
        } else if (event.id.isNotEmpty) {
          repoRouters.removeMarketCenterById(event.id);
        }
      }

      emit(
        state.copyWith(
          todayRouters: repoRouters.todayRouters,
          curSession: repoUser.lastDay.listSessions.last,
          shouldShowDaySelection:
              false, // Скрываем выбор дня после начала сессии
          isFree: repoRouters.todayRouters.isEmpty,
          totalTT: repoRouters.todayRouters.length,
        ),
      );
    }
  }

  /// добавление dataMatrix
  Future<void> _onAddMatrixEvent(
    AddMatrixEvent event,
    Emitter<MainState> emit,
  ) async {
    UserRepository repo = Get.find<UserRepository>();
    String answer = await repo.addMatrix(id: event.id);
    if (answer.isNotEmpty) {
      emit(state.copyWith(error: answer));
    } else {
      emit(
        state.copyWith(
          dayHystorySession: repo.lastDay,
          curSession: repo.lastDay.listSessions.last,
        ),
      );
    }
  }

  Future<void> _onUpdateMatrixCodeEvent(
    UpdateMatrixCodeEvent event,
    Emitter<MainState> emit,
  ) async {
    final repo = Get.find<UserRepository>();
    final answer = await repo.updateMatrixCode(
      oldCode: event.oldCode,
      newCode: event.newCode,
    );
    if (answer.isNotEmpty) {
      emit(state.copyWith(error: answer));
      return;
    }
    emit(
      state.copyWith(
        dayHystorySession: repo.lastDay,
        curSession: repo.lastDay.listSessions.last,
        error: '',
      ),
    );
  }

  Future<void> _onDeleteMatrixCodeEvent(
    DeleteMatrixCodeEvent event,
    Emitter<MainState> emit,
  ) async {
    final repo = Get.find<UserRepository>();
    final answer = await repo.deleteMatrixCode(code: event.code);
    if (answer.isNotEmpty) {
      emit(state.copyWith(error: answer));
      return;
    }
    emit(
      state.copyWith(
        dayHystorySession: repo.lastDay,
        curSession: repo.lastDay.listSessions.last,
        error: '',
      ),
    );
  }

  /// закрытие дня
  Future<void> _onClosedayEvent(
    ClosedayEvent event,
    Emitter<MainState> emit,
  ) async {
    UserRepository repo = Get.find<UserRepository>();

    emit(state.copyWith(isLoading: true));
    String answer = await repo.closeDay();
    emit(state.copyWith(isLoading: false));

    if (answer.isNotEmpty) {
      emit(state.copyWith(error: answer));
      await Future.delayed(const Duration(seconds: 5));
      emit(state.copyWith(error: ''));
    } else {
      // ПОЛНЫЙ РЕСТАРТ после закрытия дня - как при первом заходе
      // Создаем новый день и устанавливаем состояние "закрыт"
      await repo.appendClosedEmptyDayAfterDayClose();

      // Загружаем роутеры для нового дня
      RoutersRepository routersRepo = Get.find<RoutersRepository>();
      List<MarketCenter> todayRouters = routersRepo.todayRouters;
      Map<String, dynamic> progress = routersRepo.getDayProgress();
      Map<String, dynamic> unsentSessions = repo.getAllUnsentSessions();

      // Полностью очищаем состояние - как при первом заходе
      emit(
        state.copyWith(
          dayHystorySession: repo.lastDay,
          curSession: SessionScan.init(),
          todayRouters: todayRouters,
          dayProgress: progress,
          unsentSessions:
              unsentSessions['unsentByDay'] as Map<String, List<SessionScan>>,
          hasUnsentSessions: unsentSessions['hasUnsent'] as bool,
          shouldShowDaySelection:
              !state.isFree, // Показываем выбор дня только в режиме роутеров
          totalTT: todayRouters.length,
          completedTT: 0,
          unsentTT: 0,
          isTotalDay: false,
          error: '',
          isLoading: false,
        ),
      );
    }
  }

  /// закрытие сессии
  Future<void> _onCloseSessionEvent(
    CloseSessionEvent event,
    Emitter<MainState> emit,
  ) async {
    UserRepository repo = Get.find<UserRepository>();
    RoutersRepository routersRepo = Get.find<RoutersRepository>();

    // В свободном режиме сессия должна быть добавлена при начале, не при закрытии

    // Удаляем обработанную торговую точку из списка (только в обычном режиме)
    if (state.selectedMarketCenter.id.isNotEmpty && !state.isFree) {
      routersRepo.removeMarketCenter(state.selectedMarketCenter);
    }

    // Увеличиваем счетчики
    int newCompletedTT = state.completedTT + 1;

    // Проверяем, отправилась ли последняя сессия
    bool isLastSessionUploaded = false;
    if (repo.lastDay.listSessions.isNotEmpty) {
      isLastSessionUploaded = repo.lastDay.listSessions.last.isUploaded;
    }
    int newUnsentTT = state.unsentTT + (isLastSessionUploaded ? 0 : 1);

    // Проверяем, все ли ТТ обработаны
    bool isTotalDay = newCompletedTT >= state.totalTT;

    final unsentData = repo.getAllUnsentSessions();

    emit(
      state.copyWith(
        dayHystorySession: repo.lastDay,
        curSession: repo.lastDay.listSessions.isNotEmpty
            ? repo.lastDay.listSessions.last
            : state.curSession,
        todayRouters: routersRepo.todayRouters,
        completedTT: newCompletedTT,
        unsentTT: newUnsentTT,
        isTotalDay: isTotalDay,
        shouldShowDaySelection: false, // Скрываем выбор дня после первой ТТ
        unsentSessions:
            unsentData['unsentByDay'] as Map<String, List<SessionScan>>,
        hasUnsentSessions: unsentData['hasUnsent'] as bool,
        // Если все ТТ завершены, показываем сообщение о завершении (только в режиме роутеров)
        error: (isTotalDay && !state.isFree)
            ? 'Все торговые точки обработаны!'
            : '',
      ),
    );
  }

  /// принудительная отправка всех сессий
  Future<void> _onForceUploadAllSessionsEvent(
    ForceUploadAllSessionsEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    UserRepository repo = Get.find<UserRepository>();

    final answer = await repo.forceUploadAllSessions();
    final unsentSessions = repo.getAllUnsentSessions();
    final routersRepo = Get.find<RoutersRepository>();
    final progress = routersRepo.getDayProgress();
    final totalTT = routersRepo.todayRouters.length;
    final completedTT = repo.lastDay.listSessions.length;
    var unsentTT = 0;
    for (final session in repo.lastDay.listSessions) {
      if (session.state == StateSession.close &&
          !session.isUploaded &&
          session.hasScannedCodes) {
        unsentTT++;
      }
    }
    final hasUnsent = unsentSessions['hasUnsent'] as bool;

    emit(
      state.copyWith(
        isLoading: false,
        dayHystorySession: repo.lastDay,
        curSession: repo.lastDay.listSessions.isNotEmpty
            ? repo.lastDay.listSessions.last
            : SessionScan.init(),
        unsentSessions:
            unsentSessions['unsentByDay'] as Map<String, List<SessionScan>>,
        hasUnsentSessions: hasUnsent,
        dayProgress: progress,
        totalTT: totalTT,
        completedTT: completedTT,
        unsentTT: unsentTT,
        isTotalDay: completedTT >= totalTT && totalTT > 0,
        error: answer.isEmpty
            ? (hasUnsent ? '' : 'Выгрузка на сервер выполнена')
            : answer,
      ),
    );
    await Future.delayed(const Duration(seconds: 5));
    emit(state.copyWith(error: ''));
  }

  /// загрузка неотправленных сессий
  Future<void> _onLoadUnsentSessionsEvent(
    LoadUnsentSessionsEvent event,
    Emitter<MainState> emit,
  ) async {
    UserRepository repo = Get.find<UserRepository>();
    Map<String, dynamic> unsentData = repo.getAllUnsentSessions();

    emit(
      state.copyWith(
        unsentSessions:
            unsentData['unsentByDay'] as Map<String, List<SessionScan>>,
        hasUnsentSessions: unsentData['hasUnsent'] as bool,
      ),
    );
  }

  /// отправка сессий для конкретного дня
  Future<void> _onUploadSessionsForDayEvent(
    UploadSessionsForDayEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    UserRepository repo = Get.find<UserRepository>();

    String answer = await repo.uploadSessionsForDay(event.dayKey);
    emit(state.copyWith(isLoading: false));

    if (answer.isNotEmpty) {
      emit(state.copyWith(error: answer));
      await Future.delayed(const Duration(seconds: 5));
      emit(state.copyWith(error: ''));
    } else {
      // Обновляем список неотправленных сессий
      Map<String, dynamic> unsentData = repo.getAllUnsentSessions();
      emit(
        state.copyWith(
          unsentSessions:
              unsentData['unsentByDay'] as Map<String, List<SessionScan>>,
          hasUnsentSessions: unsentData['hasUnsent'] as bool,
        ),
      );
    }
  }

  /// восстановление незавершенного дня
  Future<void> _onRestoreUnfinishedDayEvent(
    RestoreUnfinishedDayEvent event,
    Emitter<MainState> emit,
  ) async {
    RoutersRepository repo = Get.find<RoutersRepository>();
    await repo.restoreUnfinishedDay();

    emit(
      state.copyWith(
        todayRouters: repo.todayRouters,
        selectedMarketCenter: repo.todayRouters.isNotEmpty
            ? repo.todayRouters.first
            : MarketCenter.init(),
        isFree: repo.todayRouters.isEmpty,
        totalTT: repo.todayRouters.length,
      ),
    );
  }

  /// получение прогресса дня
  Future<void> _onGetDayProgressEvent(
    GetDayProgressEvent event,
    Emitter<MainState> emit,
  ) async {
    RoutersRepository routersRepo = Get.find<RoutersRepository>();
    UserRepository userRepo = Get.find<UserRepository>();

    Map<String, dynamic> progress = routersRepo.getDayProgress();
    Map<String, dynamic> unsentSessions = userRepo.getAllUnsentSessions();

    emit(
      state.copyWith(
        dayProgress: progress,
        dayHystorySession: userRepo.lastDay,
        unsentSessions:
            unsentSessions['unsentByDay'] as Map<String, List<SessionScan>>,
        hasUnsentSessions: unsentSessions['hasUnsent'] as bool,
      ),
    );
  }

  /// начало нового дня
  Future<void> _onStartNewDayEvent(
    StartNewDayEvent event,
    Emitter<MainState> emit,
  ) async {
    UserRepository userRepo = Get.find<UserRepository>();
    RoutersRepository routersRepo = Get.find<RoutersRepository>();

    // Закрываем текущий день
    await userRepo.closeDay();

    // Начинаем новый день
    routersRepo.todayRouters = routersRepo.getMarketCentersForDay(
      day: routersRepo.getCurrentDay(),
    );
    await routersRepo.saveTodayRouters();

    emit(
      state.copyWith(
        dayHystorySession: userRepo.lastDay,
        curSession: SessionScan.init(),
        todayRouters: routersRepo.todayRouters,
        selectedMarketCenter: routersRepo.todayRouters.isNotEmpty
            ? routersRepo.todayRouters.first
            : MarketCenter.init(),
      ),
    );
  }

  /// проверка первого входа пользователя
  Future<void> _onCheckFirstLoginEvent(
    CheckFirstLoginEvent event,
    Emitter<MainState> emit,
  ) async {
    final routersRepo = Get.find<RoutersRepository>();
    final userRepo = Get.find<UserRepository>();

    // Проверяем, есть ли сохраненные данные о последнем открытом дне
    final lastOpened = await routersRepo.loadLastOpenedWeekDay();

    // Проверяем, есть ли загруженные маршруты для дней недели
    final hasWeekRouters = routersRepo.weekRouters.isNotEmpty;

    // Проверяем, есть ли сессии в текущем дне
    final hasSessions = userRepo.lastDay.listSessions.isNotEmpty;

    if (lastOpened == null && hasWeekRouters) {
      // Это первый заход И есть данные о днях недели - показываем выбор дня
      emit(state.copyWith(isFirstLogin: true, shouldShowDaySelection: true));
    } else if (!hasWeekRouters) {
      // ТЕСТ: Временно не блокируем работу для тестирования свободного режима
      emit(
        state.copyWith(
          isFirstLogin: false,
          shouldShowDaySelection: false,
          // error: 'Нет данных о маршрутах. Обратитесь к администратору.',
        ),
      );
    } else if (lastOpened != null && !hasSessions) {
      // День выбран, но сессий нет - показываем выбор дня снова
      emit(state.copyWith(isFirstLogin: false, shouldShowDaySelection: true));
    } else {
      // Пользователь уже работал ранее и есть сессии
      emit(state.copyWith(isFirstLogin: false, shouldShowDaySelection: false));
    }
  }

  /// установка свободного режима
  Future<void> _onSetFreeModeEvent(
    SetFreeModeEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(state.copyWith(isFreeMode: event.isFreeMode));
  }

  Future<void> _onResendSessionEvent(
    ResendSessionEvent event,
    Emitter<MainState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    final repo = Get.find<UserRepository>();
    final answer = await repo.resendSession(event.session);
    final unsent = repo.getAllUnsentSessions();
    emit(
      state.copyWith(
        isLoading: false,
        dayHystorySession: repo.lastDay,
        unsentSessions: unsent['unsentByDay'] as Map<String, List<SessionScan>>,
        hasUnsentSessions: unsent['hasUnsent'] as bool,
        error: answer.isEmpty
            ? 'Файл выгрузки отправлен'
            : 'Не удалось выгрузить: $answer',
      ),
    );
    await Future.delayed(const Duration(seconds: 4));
    emit(state.copyWith(error: ''));
  }
}
