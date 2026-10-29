import 'package:gap/gap.dart';
import 'package:get/get.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tdtime/common/constants.dart';
import 'package:tdtime/common/ftp_diagnostics_reporter.dart';
import 'package:tdtime/data/api/api.dart';
import 'package:tdtime/domain/repository/ftp_config_repository.dart';
import 'package:tdtime/presentation/screens/main/main_scan_page.dart';
import 'package:tdtime/presentation/screens/main/setting_page.dart';
import 'package:tdtime/presentation/screens/main/widget.dart';
import 'package:tdtime/presentation/theme/theme.dart';
import 'package:tdtime/presentation/widgets/ftp_sheets.dart';
import 'package:flutter/material.dart';

class MainPage extends StatefulWidget {
  const MainPage({super.key});
  @override
  State<MainPage> createState() => MainPageState();
}

class MainPageState extends State<MainPage> {
  int selectedIndex = 0;
  final PageController pageController = PageController();
  late List<Widget> pages;

  void onItemTapped(int index) {
    setState(() {
      selectedIndex = index;
    });
    pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
    );
  }

  @override
  void initState() {
    super.initState();
    pages = [
      MainScanPage(onTabChange: onItemTapped),
      const SettingsPage(),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) => _runFtpGate());
  }

  Future<void> _runFtpGate() async {
    try {
      final api = Get.find<Api>();
      final repo = Get.find<FtpConfigRepository>();
      final c = await repo.getCredentials();
      final ok = await api
          .testFtpConnection(c.host, c.login, c.password)
          .timeout(const Duration(seconds: 32), onTimeout: () => false);
      if (!mounted || ok) {
        return;
      }
      FtpDiagnosticsReporter.report(
        stage: 'gate',
        host: c.host,
        login: c.login,
        operation: 'main_ftp_gate',
        message:
            'Проверка FTP при старте не прошла (таймаут 32 с или отказ сервера)',
        ok: false,
      );
      await showFtpUnavailableSheet(
        context: context,
        onGoToSettings: () {
          onItemTapped(1);
          pageController.jumpToPage(1);
        },
      );
    } catch (_) {
      // Не блокируем главный экран при сбое проверки FTP.
    }
  }

  @override
  void dispose() {
    pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          return;
        }
      },
      child: Scaffold(
        extendBodyBehindAppBar: true,
        backgroundColor: AppColor.blueFon,
        bottomNavigationBar: Container(
          width: MediaQuery.of(context).size.width,
          color: AppColor.blueFon,
          height: 110,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 20),
          child: Column(
            children: [
              Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(5),
                  decoration: const BoxDecoration(
                    color: AppColor.white,
                    borderRadius: BorderRadius.all(Radius.circular(35)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (int i = 0; i < pages.length; i++)
                        ButtonTab(
                          current: selectedIndex, // Текущий индекс
                          index: i, // Индекс текущей кнопки
                          onTap: onItemTapped, // Обработчик нажатия
                        ),
                    ],
                  )),
              const Gap(10),
              Center(
                  child: Text('Версия ${Get.find<PackageInfo>().version}',
                      style: AppText.text14.copyWith(
                        fontWeight: FontWeight.w400,
                      ))),
            ],
          ),
        ),
        resizeToAvoidBottomInset: false,
        body: Column(
          children: [
            if (isTest)
              Material(
                color: const Color(0xFFFFD54F),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Text(
                      'TEST: тестовая сборка (isTest=true в коде)',
                      textAlign: TextAlign.center,
                      style: AppText.text12.copyWith(
                        color: AppColor.blackText,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: PageView(
                physics: const NeverScrollableScrollPhysics(),
                controller: pageController,
                onPageChanged: (index) {
                  setState(() {
                    selectedIndex = index;
                  });
                },
                children: pages,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
