/*
==============================================================
  core/api_constants.dart — Константы API
  Сервер: 72.56.24.230:8000 (MVP без SSL)
==============================================================
*/

abstract class Api {
  // ── MVP: HTTP напрямую по IP (без SSL) ──────────────────────
  // Когда появится домен + сертификат — меняем только эту строку
  static const String baseUrl = 'https://myvpn-api.duckdns.org/api/v1';

  // ── Auth эндпоинты ───────────────────────────────────────────
  static const String telegramInit    = '$baseUrl/auth/telegram/init';
  static const String telegramCheck   = '$baseUrl/auth/telegram/check';
  static const String emailSend       = '$baseUrl/auth/email/send';
  static const String emailVerify     = '$baseUrl/auth/email/verify';

  // ── VPN эндпоинты ─────────────────────────────────────────────
  static const String vpnConfig       = '$baseUrl/vpn/config';
  static const String nodesStatus     = '$baseUrl/vpn/nodes/status';

  // ── Health ────────────────────────────────────────────────────
  static const String health          = 'http://72.56.24.230:8000/api/health';

  // ── Таймауты ─────────────────────────────────────────────────
  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 15);

  // ── Поллинг Telegram авторизации ─────────────────────────────
  static const Duration telegramPollInterval = Duration(seconds: 2);
  static const Duration telegramPollTimeout  = Duration(minutes: 5);

  // ── Кэш конфига ──────────────────────────────────────────────
  static const Duration configCacheTtl = Duration(minutes: 5);
}
 