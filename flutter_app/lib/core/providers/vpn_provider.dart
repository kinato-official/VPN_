/*
==============================================================
  core/providers/vpn_provider.dart
  Управление VPN: загрузка конфига, Platform Channel → sing-box
==============================================================
*/

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../api_constants.dart';
import 'auth_provider.dart';

// ── Состояния VPN ──────────────────────────────────────────────
enum VpnStatus { disconnected, connecting, connected, disconnecting, error }

class VpnState {
  final VpnStatus status;
  final String?   activeNode;
  final String?   errorMessage;
  final int       bytesReceived;
  final int       bytesSent;

  const VpnState({
    required this.status,
    this.activeNode,
    this.errorMessage,
    this.bytesReceived = 0,
    this.bytesSent     = 0,
  });

  bool get isConnected     => status == VpnStatus.connected;
  bool get isDisconnected  => status == VpnStatus.disconnected || status == VpnStatus.error;
  bool get isConnecting    => status == VpnStatus.connecting;
  bool get isDisconnecting => status == VpnStatus.disconnecting;
  bool get isBusy          => isConnecting || isDisconnecting;

  VpnState copyWith({
    VpnStatus? status,
    String?    activeNode,
    String?    errorMessage,
    int?       bytesReceived,
    int?       bytesSent,
  }) => VpnState(
    status:        status        ?? this.status,
    activeNode:    activeNode    ?? this.activeNode,
    errorMessage:  errorMessage  ?? this.errorMessage,
    bytesReceived: bytesReceived ?? this.bytesReceived,
    bytesSent:     bytesSent     ?? this.bytesSent,
  );
}

// ── Provider ───────────────────────────────────────────────────
final vpnProvider = StateNotifierProvider<VpnNotifier, VpnState>(
  (ref) => VpnNotifier(ref),
);

class VpnNotifier extends StateNotifier<VpnState> {
  final Ref _ref;

  /*
  ══════════════════════════════════════════════════════════════
  PLATFORM CHANNEL — мост Flutter ↔ нативный sing-box

  Канал: "com.vpnclient.app/vpn"

  Вызовы Dart → Android (MethodChannel):
    startVpn(String jsonConfig) → bool
    stopVpn()                   → bool
    getStats()                  → Map {bytesIn: int, bytesOut: int}

  Вызовы Android → Dart (callbacks через invokeMethod):
    onVpnStatusChanged(String status)
      status: "connecting" | "connected" | "disconnected" | "error:MSG"
    onStatsUpdated(Map {bytesIn, bytesOut})

  Реализация на Android:
    android/app/src/main/kotlin/com/vpnclient/app/
      ├── MainActivity.kt          ← регистрирует channel
      ├── VpnMethodHandler.kt      ← обрабатывает вызовы от Flutter
      └── SingBoxVpnService.kt     ← Android VpnService + sing-box
  ══════════════════════════════════════════════════════════════
  */
  static const _channel = MethodChannel('com.vpnclient.app/vpn');

  // Кэш конфига — скачиваем не чаще раза в 5 минут
  Map<String, dynamic>? _cachedConfig;
  DateTime?             _cacheTime;

  VpnNotifier(this._ref) : super(const VpnState(status: VpnStatus.disconnected)) {
    // Слушаем события от нативного слоя
    _channel.setMethodCallHandler(_onNativeCall);
  }

  // ── Обработка нативных событий ────────────────────────────────

  Future<dynamic> _onNativeCall(MethodCall call) async {
    switch (call.method) {

      case 'onVpnStatusChanged':
        final s = call.arguments as String;
        if (s.startsWith('error:')) {
          state = state.copyWith(
            status:       VpnStatus.error,
            errorMessage: s.substring(6),
          );
        } else {
          state = state.copyWith(status: _parseStatus(s));
        }

      case 'onStatsUpdated':
        final m = (call.arguments as Map).cast<String, int>();
        state = state.copyWith(
          bytesReceived: m['bytesIn']  ?? state.bytesReceived,
          bytesSent:     m['bytesOut'] ?? state.bytesSent,
        );
    }
  }

  VpnStatus _parseStatus(String s) => switch (s) {
    'connected'    => VpnStatus.connected,
    'connecting'   => VpnStatus.connecting,
    'disconnecting' => VpnStatus.disconnecting,
    _              => VpnStatus.disconnected,
  };

  // ── Публичные методы ──────────────────────────────────────────

  Future<void> connect() async {
    if (state.isBusy) return;
    state = state.copyWith(status: VpnStatus.connecting, errorMessage: null);

    try {
      // 1. Скачиваем конфиг с бэкенда (с кэшем)
      final config = await _fetchConfig();

      // 2. Извлекаем имя ноды для UI
      final outbounds = (config['outbounds'] as List?)?.cast<Map>();
      final proxyNode = outbounds?.firstWhere(
        (o) => o['tag'] == 'proxy',
        orElse: () => <String, dynamic>{},
      );
      final nodeName = proxyNode?['server'] as String? ?? 'VPN';

      // 3. Передаём JSON в нативный sing-box
      final ok = await _channel.invokeMethod<bool>('startVpn', jsonEncode(config));
      if (ok != true) throw Exception('Нативный слой вернул false');

      state = state.copyWith(
        status:        VpnStatus.connected,
        activeNode:    nodeName,
        bytesReceived: 0,
        bytesSent:     0,
      );
    } catch (e) {
      state = state.copyWith(
        status:       VpnStatus.error,
        errorMessage: _friendlyError(e),
      );
    }
  }

  Future<void> disconnect() async {
    if (state.isDisconnected) return;
    state = state.copyWith(status: VpnStatus.disconnecting);
    try {
      await _channel.invokeMethod<bool>('stopVpn');
    } catch (_) {
      // Даже при ошибке — переводим в disconnected
    } finally {
      state = const VpnState(status: VpnStatus.disconnected);
    }
  }

  /// Инвалидация кэша — вызывается при смене токена или принудительном обновлении
  void invalidateConfigCache() {
    _cachedConfig = null;
    _cacheTime    = null;
  }

  // ── Приватные методы ──────────────────────────────────────────

  Future<Map<String, dynamic>> _fetchConfig() async {
    // Отдаём кэш если он свежий
    final now = DateTime.now();
    if (_cachedConfig != null &&
        _cacheTime != null &&
        now.difference(_cacheTime!) < Api.configCacheTtl) {
      return _cachedConfig!;
    }

    final token = _ref.read(authProvider).token;
    if (token == null) throw Exception('Не авторизован. Войдите снова.');

    try {
      final resp = await http.get(
        Uri.parse(Api.vpnConfig),
        headers: {
          'Authorization':  'Bearer $token',
          'Content-Type':   'application/json',
          HttpHeaders.acceptLanguageHeader: 'ru',
        },
      ).timeout(Api.connectTimeout);

      if (resp.statusCode == 200) {
        final config = jsonDecode(resp.body) as Map<String, dynamic>;
        _cachedConfig = config;
        _cacheTime    = now;
        return config;
      } else if (resp.statusCode == 401) {
        throw Exception('Сессия истекла. Войдите снова.');
      } else if (resp.statusCode == 503) {
        throw Exception('Серверы временно недоступны. Попробуйте позже.');
      } else {
        throw Exception('Ошибка сервера: ${resp.statusCode}');
      }
    } on SocketException {
      // Нет сети — пробуем кэш
      if (_cachedConfig != null) return _cachedConfig!;
      throw Exception('Нет подключения к интернету');
    }
  }

  String _friendlyError(Object e) {
    final msg = e.toString().replaceFirst('Exception: ', '');
    if (msg.contains('Permission')) return 'Разрешите VPN в настройках';
    if (msg.contains('internet') || msg.contains('SocketException')) {
      return 'Нет подключения к интернету';
    }
    return msg;
  }
}
