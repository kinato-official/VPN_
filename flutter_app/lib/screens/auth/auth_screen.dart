/*
==============================================================
  screens/auth/auth_screen.dart — Экран авторизации

  Два метода входа:
  1. Telegram Deep Link → поллинг подтверждения → JWT
  2. Email → OTP код → JWT
==============================================================
*/

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_theme.dart';
import '../../core/providers/auth_provider.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen>
    with SingleTickerProviderStateMixin {

  // Анимация появления
  late final AnimationController _fade;
  late final Animation<double>   _fadeAnim;

  // Контроллеры форм
  final _emailCtrl = TextEditingController();
  final _otpCtrl   = TextEditingController();
  final _formKey   = GlobalKey<FormState>();

  // Состояние UI
  bool _showEmailForm    = false;
  bool _otpSent          = false;
  bool _loadingTelegram  = false;
  bool _loadingEmail     = false;
  bool _tgPolling        = false;
  String? _tgPollState;      // state токен для поллинга

  // Таймер поллинга
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));
    _fadeAnim = CurvedAnimation(parent: _fade, curve: Curves.easeOut);
    _fade.forward();
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _otpCtrl.dispose();
    _fade.dispose();
    _pollTimer?.cancel();
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════════
  // TELEGRAM DEEP LINK ПОТОК
  // ══════════════════════════════════════════════════════════════

  Future<void> _startTelegramAuth() async {
    setState(() => _loadingTelegram = true);
    try {
      // Шаг 1: Инициализируем сессию у бэкенда → получаем deep_link и state
      final result = await ref.read(authProvider.notifier).initTelegramAuth();
      final deepLink = result['deep_link']!;
      final state    = result['state']!;

      // Шаг 2: Открываем Telegram с нашим deep-link
      final uri = Uri.parse(deepLink);
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw Exception('Не удалось открыть Telegram. Установите приложение.');
      }

      // Шаг 3: Начинаем поллинг — ждём пока пользователь нажмёт /start в боте
      setState(() {
        _loadingTelegram = false;
        _tgPolling       = true;
        _tgPollState     = state;
      });

      _showInfo('Telegram открыт — нажмите «Начать» в боте');

      // Запускаем фоновый поллинг
      final confirmed = await ref.read(authProvider.notifier).pollTelegramAuth(
        state,
        onTimeout: () {
          if (mounted) {
            setState(() => _tgPolling = false);
            _showError('Время ожидания истекло. Попробуйте ещё раз.');
          }
        },
      );

      if (confirmed && mounted) {
        context.go('/home');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingTelegram = false;
          _tgPolling       = false;
        });
        _showError(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  void _cancelTelegramPolling() {
    setState(() {
      _tgPolling   = false;
      _tgPollState = null;
    });
  }

  // ══════════════════════════════════════════════════════════════
  // EMAIL OTP ПОТОК
  // ══════════════════════════════════════════════════════════════

  Future<void> _sendOtp() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loadingEmail = true);
    try {
      await ref.read(authProvider.notifier).sendEmailOtp(_emailCtrl.text.trim());
      if (mounted) {
        setState(() {
          _otpSent     = true;
          _loadingEmail = false;
        });
        _showInfo('Код отправлен на ${_emailCtrl.text.trim()}');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingEmail = false);
        _showError(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _verifyOtp() async {
    final code = _otpCtrl.text.trim();
    if (code.length != 6) { _showError('Введите 6-значный код'); return; }
    setState(() => _loadingEmail = true);
    try {
      await ref.read(authProvider.notifier).verifyEmailOtp(
        email: _emailCtrl.text.trim(),
        code:  code,
      );
      if (mounted) context.go('/home');
    } catch (e) {
      if (mounted) {
        setState(() => _loadingEmail = false);
        _showError(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  // ── Уведомления ────────────────────────────────────────────────
  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content:         Text(msg),
      backgroundColor: AppColors.danger.withOpacity(0.9),
    ));
  }

  void _showInfo(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content:         Text(msg),
      backgroundColor: AppColors.accent.withOpacity(0.9),
    ));
  }

  // ══════════════════════════════════════════════════════════════
  // BUILD
  // ══════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: FadeTransition(
          opacity: _fadeAnim,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                const SizedBox(height: 64),
                _buildHeader(),
                const SizedBox(height: 56),

                // Если идёт поллинг Telegram — показываем ожидание
                if (_tgPolling) ...[
                  _buildTelegramWaiting(),
                ] else ...[
                  _buildTelegramButton(),
                  const SizedBox(height: 16),
                  _buildDivider(),
                  const SizedBox(height: 16),
                  if (!_showEmailForm)
                    _buildEmailToggleButton()
                  else
                    _buildEmailForm(),
                ],

                const SizedBox(height: 40),
                _buildFooter(),
                const SizedBox(height: 32),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Виджеты ─────────────────────────────────────────────────

  Widget _buildHeader() {
    return Column(children: [
      Container(
        width: 84, height: 84,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppColors.surface,
          border: Border.all(color: AppColors.accentDim, width: 1.5),
          boxShadow: [BoxShadow(color: AppColors.accent.withOpacity(0.2), blurRadius: 40, spreadRadius: 4)],
        ),
        child: const Icon(Icons.shield_rounded, size: 38, color: AppColors.accent),
      ),
      const SizedBox(height: 20),
      Text('Добро пожаловать', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 8),
      Text(
        'Войдите для защищённого доступа',
        style: Theme.of(context).textTheme.bodyMedium,
        textAlign: TextAlign.center,
      ),
    ]);
  }

  Widget _buildTelegramButton() {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: _loadingTelegram ? null : _startTelegramAuth,
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF2AABEE),
          padding:         const EdgeInsets.symmetric(vertical: 16),
        ),
        child: _loadingTelegram
            ? const SizedBox(height: 20, width: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.send_rounded, size: 18),
                const SizedBox(width: 10),
                Text('Войти через Telegram',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Colors.white)),
              ]),
      ),
    );
  }

  // Экран ожидания подтверждения в Telegram
  Widget _buildTelegramWaiting() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(children: [
        const SizedBox(height: 8),
        // Анимированный индикатор
        const SizedBox(
          width: 48, height: 48,
          child: CircularProgressIndicator(strokeWidth: 3, color: Color(0xFF2AABEE)),
        ),
        const SizedBox(height: 20),
        Text('Ожидание подтверждения',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          'Telegram открыт. Нажмите «Начать» (Start)\nв нашем боте для входа.',
          style: Theme.of(context).textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        TextButton(
          onPressed: _cancelTelegramPolling,
          child: Text('Отмена',
              style: TextStyle(color: AppColors.textMuted)),
        ),
      ]),
    );
  }

  Widget _buildEmailToggleButton() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () => setState(() => _showEmailForm = true),
        icon:  const Icon(Icons.email_outlined, size: 18),
        label: const Text('Войти через Email'),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 16),
        ),
      ),
    );
  }

  Widget _buildEmailForm() {
    return Form(
      key: _formKey,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Email поле
        TextFormField(
          controller:    _emailCtrl,
          keyboardType:  TextInputType.emailAddress,
          enabled:       !_otpSent,
          decoration:    const InputDecoration(
            hintText:    'example@mail.ru',
            labelText:   'Email адрес',
            prefixIcon:  Icon(Icons.email_outlined, color: AppColors.textMuted),
          ),
          validator: (v) {
            if (v == null || v.trim().isEmpty) return 'Введите email';
            if (!RegExp(r'^[^@]+@[^@]+\.[^@]+').hasMatch(v.trim())) return 'Неверный email';
            return null;
          },
        ),

        // OTP поле (появляется после отправки)
        if (_otpSent) ...[
          const SizedBox(height: 12),
          TextFormField(
            controller:     _otpCtrl,
            keyboardType:   TextInputType.number,
            textAlign:      TextAlign.center,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            style: Theme.of(context).textTheme.displayLarge?.copyWith(
              fontSize:      32,
              letterSpacing: 12,
              color:         AppColors.accent,
            ),
            decoration: const InputDecoration(
              hintText:   '000000',
              labelText:  'Код из письма',
              prefixIcon: Icon(Icons.lock_outline, color: AppColors.textMuted),
            ),
          ),
          const SizedBox(height: 8),
          GestureDetector(
            onTap: _loadingEmail ? null : () {
              setState(() => _otpSent = false);
              _sendOtp();
            },
            child: Text(
              'Отправить новый код',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color:      AppColors.accent,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ],

        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _loadingEmail ? null : (_otpSent ? _verifyOtp : _sendOtp),
            child: _loadingEmail
                ? const SizedBox(height: 20, width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(_otpSent ? 'Подтвердить код' : 'Получить код'),
          ),
        ),
        const SizedBox(height: 8),
        // Кнопка возврата к выбору метода
        if (!_otpSent)
          Center(
            child: TextButton(
              onPressed: () => setState(() => _showEmailForm = false),
              child: Text('← Назад',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
            ),
          ),
      ]),
    );
  }

  Widget _buildDivider() {
    return Row(children: [
      const Expanded(child: Divider()),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Text('или', style: Theme.of(context).textTheme.bodySmall),
      ),
      const Expanded(child: Divider()),
    ]);
  }

  Widget _buildFooter() {
    return Text(
      'Мы не собираем личные данные.\nПротокол: VLESS-Reality (Xray-core).',
      style:     Theme.of(context).textTheme.bodySmall,
      textAlign: TextAlign.center,
    );
  }
}
