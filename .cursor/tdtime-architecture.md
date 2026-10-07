# TDtime — архитектура и флоу (agent-only)

Внутренняя карта для агента. Пользователю не нужна. Перед правками FTP/сессий/истории — сверяться.  
**Код не трогать без явного утверждения плана пользователем.**

## Стек
- Flutter UI; DI: **GetX**; роутинг: **GoRouter**; экраны: **flutter_bloc** (`MainBloc`, `AuthBloc`).
- История: **Drift** (`tdtime_history.sqlite`).
- Выгрузки для 1С / заказчика: **только** FTP `user_app/*.json` (порт 21).
- `user_app/archive/{userId}/{yyyy-MM-dd}/` — **наш** страховочный бэкап на FTP (не для глаз заказчика/1С).
- Локальный архив JSON на телефоне: `ExportArchiveStore` (документы приложения, 7 дней) — тоже наш, для разбора/шаринга.

## Кто что смотрит
| Место | Кто | Зачем |
|-------|-----|--------|
| `user_app/*.json` | заказчик / 1С | **единственный** боевой канал выгрузки |
| `user_app/archive/...` | мы (поддержка) | бэкап копий, не критерий «выгрузился» |
| `ExportArchiveStore` на телефоне | мы / полевой разбор | локальные JSON + (план) статус FTP |
| UI `isUploaded` | пользователь | «на сервере» = успех именно в `user_app` |

## Entry / DI (`lib/main.dart`, `lib/domain/injects.dart`)
1. `LastScanLog` → `PackageInfo` → `AppDatabase`
2. `FtpConfigRepository` → `DioClient` → `Api`
3. `UserRepository.init` → `RoutersRepository.init` → `PortMatrixRepository.init`
4. `AuthBloc` → `MainBloc`
5. Если `isReg`: фон `restoreExportArchiveFromFtp` (наш archive → локалка/история)

`RoutersRepository.init`: local-first, маршруты с FTP в фоне.

## Роутинг
- `isReg` → `/main`, иначе `/splash` → `/auth`
- `/main/matrix` — сессия ТТ; `/main/history` — история / resend

## Модель
- День `HystorySessions` / ТТ `SessionScan` + Drift таблицы дней, сессий, строк DataMatrix.
- **`isUploaded`**: успех выгрузки в **`user_app`**. Не означает «заказчик уже забрал файл». Не зависит от удачи копии в `archive/`.

## Флоу рабочего дня
1. Вход → `/main`
2. Маршруты (локалка + фон) → route / free
3. Старт ТТ → `/main/matrix` → сканы в Drift
4. Закрытие ТТ (`closeSession`):
   - локально `close` + `isUploaded=false`
   - локальный архив JSON
   - FTP **боевой** `user_app` (обязательный критерий успеха)
   - FTP `archive/` — best effort, сбой не ломает успех `user_app`
   - `isUploaded=true` только если боевой upload ок
5. Закрытие дня / «Отправить все» / resend — повтор боевой выгрузки

## FTP
Цепочка: `closeSession` → `_uploadSessionToFtp` → `Api.uploadSessionExport`
1. После connect: `TYPE I` / `TransferType.binary`.
2. STOR во временное `{name}.uploading` → SIZE > 0 и SIZE == local → rename в `{name}`; иначе DELE + retry (до 2). Финальный json для 1С только после проверки.
3. Боевой каталог: `user_app`; `archive/` — best effort.
4. `const isTest` в `constants.dart` (default false) — только баннер на главной; включать вручную для тестовых сборок.

Проверка «связь есть» = только connect, не STOR.

## Известные баги процесса/кода (контекст жалобы 1.0.38)
- SIZE fail → delete файла в `user_app` → «связь есть, файлов нет»
- live+archive в одном таймауте
- forceUpload: пустой успех + UI `hasUnsent=false` насильно
- локальный архив без явного статуса FTP → путаница «на телефоне есть = на FTP есть»
- агент не должен править код без утверждённого плана

## Процесс агента
1. Обсуждение → 2. План → 3. Утверждение → 4. Код  
APK только по просьбе → `D:\Temp\tdtime_1_{build}.apk`  
Перед задачей: `git fetch` + merge по `git-workflow.mdc`.
