/*
==============================================================
  core/providers/auth_provider.dart
  Управление JWT токеном, Telegram Deep Link поллинг, Email OTP
==============================================================
*/

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../api_constants.dart';

// ── SharedPreferences провайдер ────────────────────────────────
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('Инициализируйте через overrideWithValue в main.dart');
});

// ── Состояние Auth ─────────────────────────────────────────────
class AuthState {
  final String? token;
  final String? userId;
  final bool isAuthenticated;

  const AuthState({this.token, this.userId, this.isAuthenticated = false});
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(ref.watch(sharedPreferencesProvider));
});

class AuthNotifier extends StateNotifier<AuthState> {
  final SharedPreferences _prefs;
  static const _kToken  = 'auth_token';
  static const _kUserId = 'auth_user_id';

  AuthNotifier(this._prefs) : super(const AuthState()) {
    _loadSaved();
  }

  void _loadSaved() {
    final t = _prefs.getString(_kToken);
    final u = _prefs.getString(_kUserId);
    if (t != null && u != null) {
      state = AuthState(token: t, userId: u, isAuthenticated: true);
    }
  }

  Future<void> _persist(String token, String userId) async {
    await _prefs.setString(_kToken,  token);
    await _prefs.setString(_kUserId, userId);
    state = AuthState(token: token, userId: userId, isAuthenticated: true);
  }

  // ── Telegram Deep Link ──────────────────────────────────────

  /// Шаг 1: инициализируем сессию у бэкенда
  /// Возвращает {deep_link, state}
  Future<Map<String, String>> initTelegramAuth() async {
    final resp = await http.post(
      Uri.parse(Api.telegramInit),
      headers: {'Content-Type': 'application/json'},
    ).timeout(Api.connectTimeout);

    if (resp.statusCode != 200) {
      throw Exception(_parseError(resp.body));
    }
    final body = jsonDecode(resp.body) as Map<String, dynamic>;
    return {
      'deep_link': body['deep_link'] as String,
      'state':     body['state']     as String,
    };
  }

  /// Шаг 2: поллим статус сессии пока пользователь не подтвердит в Telegram
  /// При confirmed=true — сохраняем JWT и возвращаем true
  Future<bool> pollTelegramAuth(
    String state, {
    void Function()? onTimeout,
  }) async {
    final deadline = DateTime.now().add(Api.telegramPollTimeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future.delayed(Api.telegramPollInterval);
      try {
        final resp = await http.get(
          Uri.parse('${Api.telegramCheck}?state=$state'),
          headers: {'Content-Type': 'application/json'},
        ).timeout(Api.connectTimeout);

        if (resp.statusCode == 200) {
          final body = jsonDecode(resp.body) as Map<String, dynamic>;
          if (body['confirmed'] == true) {
            final token  = body['access_token'] as String;
            final userId = body['user_id']      as String;
            await _persist(token, userId);
            return true;
          }
        } else if (resp.statusCode == 408) {
          // Timeout от сервера
          break;
        }
      } on SocketException {
        // Нет сети — продолжаем ждать
      } catch (_) {
        // Игнорируем временные ошибки
      }
    }
    onTimeout?.call();
    return false;
  }

  // ── Email OTP ───────────────────────────────────────────────

  Future<void> sendEmailOtp(String email) async {
    final resp = await http.post(
      Uri.parse(Api.emailSend),
      headers: {'Content-Type': 'application/json'},
      body:    jsonEncode({'email': email}),
    ).timeout(Api.connectTimeout);

    if (resp.statusCode != 200) {
      throw Exception(_parseError(resp.body));
    }
  }

  Future<void> verifyEmailOtp({required String email, required String code}) async {
    final resp = await http.post(
      Uri.parse(Api.emailVerify),
      headers: {'Content-Type': 'application/json'},
      body:    jsonEncode({'email': email, 'code': code}),
    ).timeout(Api.connectTimeout);

    if (resp.statusCode == 200) {
      final body   = jsonDecode(resp.body) as Map<String, dynamic>;
      final token  = body['access_token'] as String;
      final userId = body['user_id']      as String;
      await _persist(token, userId);
    } else {
      throw Exception(_parseError(resp.body));
    }
  }

  // ── Утилиты ─────────────────────────────────────────────────

  Future<void> logout() async {
    await _prefs.remove(_kToken);
    await _prefs.remove(_kUserId);
    state = const AuthState();
  }

  String _parseError(String body) {
    try {
      final j = jsonDecode(body) as Map<String, dynamic>;
      return j['detail'] as String? ?? 'Неизвестная ошибка';
    } catch (_) {
      return 'Ошибка сервера';
    }
  }
}
