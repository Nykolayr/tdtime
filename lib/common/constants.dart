const apiUrl = '';
const serverPath = '';

/// POST JSON — диагностика FTP (тот же канал, что Padelista crash-logs).
const ftpDiagnosticsPostUrl = 'https://redmobi.ru/api/debug/tdtime-ftp';
const ftpDiagnosticsDebugKey = 'padelista-boot-diag-2026';
// const hostFtp = 'danilagames.ru';
const hostFtp = '185.155.96.30';
// const loginFtp = 'autogie1_todo';
const loginFtp = 'User_app';
// const passFtp = 'Red_668483';
const passFtp = 'Aa741963';

/// Тестовая сборка (баннер на главной). В полевой APK всегда `false`.
/// Включать только вручную по просьбе для тестовых прогонов.
const bool isTest = false;
