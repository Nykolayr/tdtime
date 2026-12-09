# Сборка Android (AAB/APK) — ТД Время (`tdtime`)

**Slug:** `tdtime` (из `pubspec.yaml` → `name: tdtime`)  
**Package:** `com.hpace.tdtime`

## Релизный флоу (всегда в таком порядке)

1. Закоммитить все изменения по фичам/багфиксам (если ещё не в git).
2. **Поднять версию** в `pubspec.yaml`: `1.0.N+N` (и `versionName`, и `versionCode` после `+`).
3. Собрать **release APK** (или AAB для стора).
4. Скопировать артефакт в **`D:\Temp`** с именем `{slug}_1_{buildNumber}.apk`.
5. **Коммит** версии (и `.cursor`, если менялся чеклист).
6. **`git pull`** (если ветка отстаёт) → **`git push`**.

## Имя файла в D:\Temp

`tdtime_1_{buildNumber}.apk` или `tdtime_1_{buildNumber}.aab`

- `buildNumber` — число после `+` в `pubspec.yaml` (`1.0.31+31` → `31`)
- `1` — фиксированный префикс для единообразия в команде

Пример: `tdtime_1_31.apk`

## Подпись release

1. `upload-keystore.jks` в `android/app/` (не в git)
2. `android/key.properties` из `key.properties.example` (не в git)
3. `android/app/build.gradle` — `signingConfigs.release`

**Один keystore** для Google Play и RuStore. Сохраните копию `.jks` и пароли отдельно — без них обновления в сторе невозможны.

## Сборка и копирование (PowerShell)

```powershell
cd D:\Projects\TDtime\tdtime
$slug = "tdtime"
# Подставить build из pubspec после +, например 31
$build = 31

# Если сборка падает на скачивании sqlite3 с GitHub — прекомпиляция в tool/:
# (pubspec: hooks.user_defines.sqlite3.source = test-sqlite3, directory = tool/ — слэш обязателен)
powershell -ExecutionPolicy Bypass -File tool\prefetch_sqlite_android.ps1

# Канон с 1.0.50 (Flutter 3.50+, коммит 85d41ed) — НЕ откатывать:
# - Gradle wrapper 9.5.0, AGP 9.3.1, Kotlin 2.4.20
# - gradle.properties: android.newDsl=false + android.builtInKotlin=false (legacy-режим для pub-плагинов)
# - google() ПЕРВЫМ в repositories (aliyun флаки по TLS — только запасным)
# - flutter_bluetooth_classic_serial вендорен в third_party (compileSdk 36) через dependency_overrides
# - полная инструкция: ~/.devin/rules/apk-build-flutter350.md
# Старый канон (Gradle 8.14/AGP 8.11.1) под Flutter 3.50+ НЕ собирается.

flutter pub get
flutter build apk --release --target-platform android-arm,android-arm64,android-x64
New-Item -ItemType Directory -Force -Path "D:\Temp" | Out-Null
Copy-Item -Force "build\app\outputs\flutter-apk\app-release.apk" "D:\Temp\${slug}_1_${build}.apk"
Get-Item "D:\Temp\${slug}_1_${build}.apk"
```

AAB (Google Play / RuStore):

```powershell
flutter build appbundle --release
Copy-Item -Force "build\app\outputs\bundle\release\app-release.aab" "D:\Temp\${slug}_1_${build}.aab"
Get-Item "D:\Temp\${slug}_1_${build}.aab"
```

## Anti-loop (агент / сборка APK·AAB)

Канон также в `D:\Projects\_my_template\digitalsquare\.cursor\android_release.md`.

1. **Один билд.** Пока нет `Built` / `BUILD FAILED` — второй `flutter build` не запускать.
2. **Сначала причина.** Ошибка → лог → одна фраза → один фикс → «ок». Не крутить Gradle/AGP пачкой.
3. **Шаблон раньше догадок.** `D:\Projects\_my_template\digitalsquare` (+ этот файл), потом правки.
4. **Тишина ≠ зависание.** `Running Gradle task…` 5–15 мин без строк — ждать, не убивать процесс.
5. **Lock.** `Timeout waiting to lock` → один `gradlew --stop` с `%USERPROFILE%\.gradle` → снова один билд.
6. **Кэш:** `$env:GRADLE_USER_HOME = "$env:USERPROFILE\.gradle"`.

## Перед загрузкой в стор

- [ ] `version` / `versionCode` выше предыдущей в консоли
- [ ] `applicationId` = `com.hpace.tdtime`
- [ ] Release подписан **release** keystore (когда настроен)
- [ ] APK лежит в `D:\Temp` с правильным именем

## Git после сборки

```powershell
git add pubspec.yaml
git commit -m "chore: версия 1.0.31+31, release APK"
git pull --rebase origin dev   # или merge, если принято в команде
git push origin dev
```

Коммит с кодом фич — **отдельно** от bump версии или одним коммитом по договорённости; версию в `pubspec.yaml` поднимать **перед** сборкой APK.
