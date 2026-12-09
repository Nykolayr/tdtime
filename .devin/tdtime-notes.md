# TDtime — рабочие заметки (Devin)

Каноничная карта архитектуры: `.cursor/tdtime-architecture.md` + `.cursor/rules/*.mdc`.
Релизные чеклисты: `.cursor/android_release.md`, `.cursor/ios_release.md`.

## Проект
- ТД Время, `com.hpace.tdtime`, Flutter ≥3.41.6 / Dart ≥3.11.4.
- UI: flutter_bloc (`MainBloc`, `AuthBloc`); DI: GetX через `lib/domain/injects.dart`;
  роутинг: go_router; БД: Drift (`tdtime_history.sqlite`); сканер: mobile_scanner;
  Bluetooth Port Matrix: flutter_bluetooth_classic_serial; FTP: ftpconnect; гео: geolocator.
- Флоу дня: вход → `/main` (маршруты/free) → QR ТТ → `/main/matrix` (DataMatrix/PDF417/Port Matrix)
  → `closeSession` → локально + FTP.

## FTP (главное)
- Хост/учётка: `lib/common/constants.dart` (не дублировать в ответы/коммиты).
- `user_app/*.json` — ЕДИНСТВЕННЫЙ боевой канал для 1С/заказчика. `isUploaded` = успех именно сюда.
- `user_app/archive/{userId}/{yyyy-MM-dd}/` — наш бэкап, best-effort, не критерий.
- Локально: `ExportArchiveStore` (документы, 7 дней) + sidecar `.ftp.json` со статусом.
- Upload: `TYPE I` → STOR `{name}.uploading` → SIZE>0 и ==local → rename; иначе DELE+retry (до 2).
- Пустой `DataMatrix` на FTP не уходит. Закрытие ТТ offline-first: FTP не блокирует выход.
- Диагностика: POST на `ftpDiagnosticsPostUrl` в constants.dart; `tool/ftp_smoke/` — python smoke-скрипты
  (содержат креды Beget — не коммитить лишнее, не светить).

## Git
- Ветка разработчика: `nykolay` (трек `hpace/nykolay`). Remote: `hpace` (рабочий), `origin` (main/dev).
- Перед задачей: `git fetch --all`, merge чужих веток/`main` при необходимости. Без `push --force` в `main`.
- Commit/push — только по явной просьбе.

## Релизы
- Версия `1.0.N+N` в pubspec; bump ПЕРЕД сборкой.
- APK/AAB — только по явной просьбе → `D:\Temp\tdtime_1_{build}.apk` (slug `tdtime`, префикс `1`).
- Android: если падает на sqlite3 — `tool/prefetch_sqlite_android.ps1`; канон с 1.0.50 — Gradle 9.5.0/AGP 9.3.1/Kotlin 2.4.20
  + legacy-флаги + third_party bluetooth (см. `~/.devin/rules/apk-build-flutter350.md`). Старый канон 8.14 недействителен.
- iOS: только Mac (`ios/Runner.xcworkspace`, Team T24GH9MPR8, min iOS 15.0).
- `isTest` в constants.dart — баннер тестовой сборки, в поле `false`.

## Процесс (жёстко)
Обсуждение → план → «утверждаю/делай» → код. Без плана код не трогать.
См. `.cursor/rules/agent-discipline.mdc` и локальные правила workflow-stages.

## Контур заказчика (из прод-логов, 16.11.2026)
- Новый FTP заказчика: `89.169.46.195` (SFTPGo 2.7.1, Yandex Cloud). Логин `user_add` (латиница!).
  Пароль нам неизвестен — у заказчика. SFTP у SFTPGo слушает :2022.
- Диагностика с устройств: `GET https://redmobi.ru/api/debug/tdtime-ftp?key=<ftpDiagnosticsDebugKey>&limit=100`
  (сервер хранит последние 200 записей, `redmobi_server/data/tdtime-ftp.jsonl`,
  endpoint в `api/controllers/debugCrashController.js`).
- Картина в поле: iPhone, 1.0.44, все на .89, 0 успехов — таймауты 30с (PASV/данные),
  rename-фейлы, 530 (у одного кириллическая «е» в логине). Подозрение: закрытый
  passive range в security group YC + defender SFTPGo на мобильные IP.

## Состояние на 2026-11-16 (незакоммичено)
- `pubspec.yaml`: bump до 1.0.45+45 (в файле, не в git).
- `session_page.dart`: код в списке теперь показывается целиком с ellipsis (убрана обрезка хвоста `_displayCode`).
- `tool/ftp_smoke/*.py` — untracked диагностические скрипты.
- `ios/build/PIFCache` — мусорные удаления build-кэша (не правки кода).
- `.cursor/ios_release.md` говорит «текущая 1.0.41+41» — устарело, в pubspec уже 45.
- Бэклог из `td_time.txt` (корень workspace): отмена сканирования точки, завершение посещения ТТ,
  запрет DataMatrix при посещении, таймаут 3с, сканирование человека в настройках, серый экран.
