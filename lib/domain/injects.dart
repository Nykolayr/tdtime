import 'package:flutter_easylogger/flutter_logger.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tdtime/common/last_scan_log.dart';
import 'package:tdtime/data/api/api.dart';
import 'package:tdtime/data/api/dio_client.dart';
import 'package:tdtime/domain/repository/ftp_config_repository.dart';
import 'package:tdtime/data/drift/app_database.dart';
import 'package:tdtime/domain/repository/routers_repository.dart';
import 'package:tdtime/domain/repository/port_matrix_repository.dart';
import 'package:tdtime/domain/repository/user_repository.dart';
import 'package:tdtime/presentation/screens/auth/bloc/auth_bloc.dart';
import 'package:tdtime/presentation/screens/main/bloc/main_bloc.dart';
import 'package:dio/dio.dart';
import 'package:get/get.dart';

/// внедряем зависимости
Future initMain() async {
  await LastScanLog.load();

  await Get.putAsync(() async {
    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    return packageInfo;
  });

  try {
    await Get.putAsync(() async => AppDatabase());
  } catch (e) {
    Logger.e('AppDatabase = $e');
    return 'appDatabase $e';
  }

  // FTP/Api до репозиториев: иначе init/restore падают на Get.find.
  try {
    Get.put<FtpConfigRepository>(FtpConfigRepository());
    Get.put<DioClient>(DioClient(Dio()));
    Get.put<Api>(Api());
  } catch (e) {
    Logger.e('DioClient = $e');
    return 'DioClient $e';
  }

  try {
    await Get.putAsync(() async {
      final userRepository = UserRepository();
      await userRepository.init();
      return userRepository;
    });
  } catch (e) {
    Logger.e('UserRepository = $e');
    return 'user $e';
  }

  try {
    await Get.putAsync(() async {
      final routersRepository = RoutersRepository();
      await routersRepository.init();
      return routersRepository;
    });
  } catch (e) {
    Logger.e('RoutersRepository = $e');
    return 'routers $e';
  }

  try {
    await Get.putAsync(() async {
      final portMatrixRepository = PortMatrixRepository();
      await portMatrixRepository.init();
      return portMatrixRepository;
    });
  } catch (e) {
    Logger.e('PortMatrixRepository = $e');
    return 'portMatrix $e';
  }

  try {
    Get.put<AuthBloc>(AuthBloc());
  } catch (e) {
    Logger.e('AuthBloc = $e');
  }
  try {
    Get.put<MainBloc>(MainBloc());
  } catch (e) {
    Logger.e('mainbloc = $e');
    return 'bloc $e';
  }

  // Архив с FTP — только после DI, в фоне (не блокирует первый кадр).
  final userRepo = Get.find<UserRepository>();
  if (userRepo.isReg) {
    // ignore: unawaited_futures
    userRepo.restoreExportArchiveFromFtp().then((_) {
      try {
        Get.find<MainBloc>().add(LoadUnsentSessionsEvent());
        Get.find<MainBloc>().add(GetDayProgressEvent());
      } catch (_) {}
    });
  }

  return '';
}
