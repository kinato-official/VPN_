/*
==============================================================
  screens/home/home_screen.dart — Главный экран

  Элементы:
  - Большая кнопка Connect с анимацией пульсации / свечения
  - Статус (подключено / подключение / ошибка)
  - Таймер сессии и имя ноды
  - Статистика трафика ↓↑
==============================================================
*/

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_theme.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/providers/vpn_provider.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with TickerProviderStateMixin {

  // Пульсация (disconnected)
  late final AnimationController _pulse;
  late final Animation<double>   _pulseAnim;
  // Вращение (connecting)
  late final AnimationController _spin;
  late final Animation<double>   _spinAnim;
  // Свечение (connected)
  late final AnimationController _glow;
  late final Animation<double>   _glowAnim;

  // Таймер сессии
  Timer?    _sessionTimer;
  Duration  _sessionDuration = Duration.zero;
  DateTime? _connectedAt;

  @override
  void initState() {
    super.initState();

    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 2000))
      ..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.94, end: 1.06)
        .animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut));

    _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))
      ..repeat();
    _spinAnim = Tween<double>(begin: 0, end: 2 * math.pi)
        .animate(CurvedAnimation(parent: _spin, curve: Curves.linear));

    _glow = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))
      ..repeat(reverse: true);
    _glowAnim = Tween<double>(begin: 0.35, end: 1.0)
        .animate(CurvedAnimation(parent: _glow, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _pulse.dispose();
    _spin.dispose();
    _glow.dispose();
    _sessionTimer?.cancel();
    super.dispose();
  }

  // ── Таймер сессии ─────────────────────────────────────────────

  void _startSessionTimer() {
    _connectedAt = DateTime.now();
    _sessionTimer?.cancel();
    _sessionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_connectedAt != null && mounted) {
        setState(() => _sessionDuration = DateTime.now().difference(_connectedAt!));
      }
    });
  }

  void _stopSessionTimer() {
    _sessionTimer?.cancel();
    setState(() {
      _sessionDuration = Duration.zero;
      _connectedAt = null;
    });
  }

  // ── VPN управление ────────────────────────────────────────────

  Future<void> _toggle() async {
    final vpn = ref.read(vpnProvider);
    if (vpn.isBusy) return;

    if (vpn.isConnected) {
      await ref.read(vpnProvider.notifier).disconnect();
      _stopSessionTimer();
    } else {
      await ref.read(vpnProvider.notifier).connect();
      if (ref.read(vpnProvider).isConnected) {
        _startSessionTimer();
      }
    }
  }

  // ── Форматирование ────────────────────────────────────────────

  String _fmtDuration(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String _fmtBytes(int bytes) {
    if (bytes < 1024)           return '$bytes Б';
    if (bytes < 1024 * 1024)    return '${(bytes / 1024).toStringAsFixed(1)} КБ';
    if (bytes < 1024 * 1024 * 1024)
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} ГБ';
  }

  // ══════════════════════════════════════════════════════════════
  // BUILD
  // ══════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    final vpn = ref.watch(vpnProvider);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(children: [
          _buildAppBar(),
          Expanded(child: Center(child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildStatusBadge(vpn),
              const SizedBox(height: 44),
              _buildConnectButton(vpn),
              const SizedBox(height: 36),
              _buildSessionInfo(vpn),
            ],
          ))),
          _buildTrafficBar(vpn),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }

  // ── Виджеты ─────────────────────────────────────────────────

  Widget _buildAppBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(children: [
        const Icon(Icons.shield_rounded, color: AppColors.accent, size: 22),
        const SizedBox(width: 8),
        Text('VPN', style: Theme.of(context).textTheme.titleLarge),
        const Spacer(),
        IconButton(
          icon:    const Icon(Icons.logout_rounded, color: AppColors.textMuted, size: 20),
          tooltip: 'Выйти',
          onPressed: () => _showLogoutDialog(),
        ),
      ]),
    );
  }

  Widget _buildStatusBadge(VpnState vpn) {
    final (label, color) = switch (vpn.status) {
      VpnStatus.connected    => ('Подключено',    AppColors.connected),
      VpnStatus.connecting   => ('Подключение…',  AppColors.warning),
      VpnStatus.disconnecting=> ('Отключение…',   AppColors.warning),
      VpnStatus.error        => ('Ошибка',        AppColors.danger),
      _                      => ('Не подключено', AppColors.textMuted),
    };

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: Row(key: ValueKey(label), mainAxisSize: MainAxisSize.min, children: [
        Container(width: 8, height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle, color: color,
            boxShadow: [BoxShadow(color: color.withOpacity(0.6), blurRadius: 6)],
          ),
        ),
        const SizedBox(width: 8),
        Text(label, style: Theme.of(context).textTheme.titleLarge?.copyWith(color: color)),
      ]),
    );
  }

  Widget _buildConnectButton(VpnState vpn) {
    final Color btnColor = switch (vpn.status) {
      VpnStatus.connected    => AppColors.connected,
      VpnStatus.connecting ||
      VpnStatus.disconnecting => AppColors.warning,
      VpnStatus.error        => AppColors.danger,
      _                      => AppColors.accent,
    };

    return GestureDetector(
      onTap: vpn.isBusy ? null : _toggle,
      child: AnimatedBuilder(
        animation: Listenable.merge([_pulse, _spin, _glow]),
        builder: (context, _) {
          final scale = vpn.isDisconnected ? _pulseAnim.value : 1.0;
          final glow  = vpn.isConnected    ? _glowAnim.value : (vpn.isBusy ? 1.0 : 0.4);

          return Transform.scale(
            scale: scale,
            child: Container(
              width: 200, height: 200,
              decoration: BoxDecoration(
                shape:     BoxShape.circle,
                boxShadow: [
                  BoxShadow(color: btnColor.withOpacity(0.12 * glow), blurRadius: 80, spreadRadius: 20),
                  BoxShadow(color: btnColor.withOpacity(0.28 * glow), blurRadius: 40, spreadRadius: 8),
                  BoxShadow(color: btnColor.withOpacity(0.50 * glow), blurRadius: 16, spreadRadius: 2),
                ],
              ),
              child: Stack(alignment: Alignment.center, children: [
                // Внешнее кольцо
                Container(width: 200, height: 200,
                  decoration: BoxDecoration(
                    shape:  BoxShape.circle,
                    border: Border.all(color: btnColor.withOpacity(0.25), width: 1.5),
                  ),
                ),
                // Вращающийся arc при connecting
                if (vpn.isBusy)
                  Transform.rotate(
                    angle: _spinAnim.value,
                    child: Container(
                      width: 188, height: 188,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: SweepGradient(colors: [
                          btnColor.withOpacity(0.9),
                          btnColor.withOpacity(0),
                        ]),
                      ),
                    ),
                  ),
                // Основной круг кнопки
                AnimatedContainer(
                  duration: const Duration(milliseconds: 400),
                  width: 170, height: 170,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.surface,
                    border: Border.all(color: btnColor, width: 2.5),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        child: Icon(
                          vpn.isBusy
                              ? Icons.sync_rounded
                              : Icons.power_settings_new_rounded,
                          key:   ValueKey(vpn.status),
                          size:  52,
                          color: btnColor,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        vpn.isConnected     ? 'Отключить'
                            : vpn.isBusy    ? 'Подождите'
                            : 'Подключить',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color:      btnColor,
                          fontWeight: FontWeight.w600,
                          fontSize:   13,
                        ),
                      ),
                    ],
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSessionInfo(VpnState vpn) {
    if (vpn.isConnected) {
      return Column(children: [
        // Таймер сессии
        Text(
          _fmtDuration(_sessionDuration),
          style: Theme.of(context).textTheme.displayLarge?.copyWith(
            fontSize:     36,
            fontWeight:   FontWeight.w300,
            letterSpacing: 4,
            color:        AppColors.connected,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (vpn.activeNode != null) ...[
          const SizedBox(height: 6),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            const Icon(Icons.dns_rounded, size: 12, color: AppColors.textMuted),
            const SizedBox(width: 4),
            Text(vpn.activeNode!,
                style: Theme.of(context).textTheme.bodySmall),
          ]),
        ],
        // Ошибка (если была)
        if (vpn.errorMessage != null) ...[
          const SizedBox(height: 8),
          Text(vpn.errorMessage!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.danger),
              textAlign: TextAlign.center),
        ],
      ]);
    }

    if (vpn.status == VpnStatus.error) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Text(
          vpn.errorMessage ?? 'Ошибка подключения',
          style:     Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.danger),
          textAlign: TextAlign.center,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Text(
        'Нажмите кнопку для защиты\nвашего соединения',
        style:     Theme.of(context).textTheme.bodyMedium,
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildTrafficBar(VpnState vpn) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        decoration: BoxDecoration(
          color:        AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border:       Border.all(color: AppColors.border),
        ),
        child: Row(children: [
          Expanded(child: _trafficCell(
            icon:  Icons.arrow_downward_rounded,
            color: AppColors.connected,
            label: 'Загружено',
            value: _fmtBytes(vpn.bytesReceived),
          )),
          Container(width: 1, height: 52, color: AppColors.border),
          Expanded(child: _trafficCell(
            icon:  Icons.arrow_upward_rounded,
            color: AppColors.accent,
            label: 'Отправлено',
            value: _fmtBytes(vpn.bytesSent),
          )),
        ]),
      ),
    );
  }

  Widget _trafficCell({
    required IconData icon,
    required Color    color,
    required String   label,
    required String   value,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          Text(value,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600, fontSize: 14)),
        ]),
      ]),
    );
  }

  // ── Диалог выхода ─────────────────────────────────────────────

  void _showLogoutDialog() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title:   const Text('Выйти из аккаунта?'),
        content: const Text('Соединение будет прервано.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await ref.read(vpnProvider.notifier).disconnect();
              await ref.read(authProvider.notifier).logout();
              if (mounted) context.go('/auth');
            },
            child: const Text('Выйти',
                style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
  }
}
