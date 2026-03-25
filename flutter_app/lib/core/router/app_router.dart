/*
==============================================================
  core/router/app_router.dart
  go_router с защитой маршрутов (redirect по JWT)
==============================================================
*/

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../screens/auth/auth_screen.dart';
import '../../screens/home/home_screen.dart';
import '../providers/auth_provider.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final authState = ref.watch(authProvider);

  return GoRouter(
    initialLocation: authState.isAuthenticated ? '/home' : '/auth',
    redirect: (context, state) {
      final loggedIn = ref.read(authProvider).isAuthenticated;
      final onAuth   = state.matchedLocation == '/auth';

      if (!loggedIn && !onAuth) return '/auth';
      if (loggedIn  &&  onAuth) return '/home';
      return null;
    },
    routes: [
      GoRoute(path: '/auth', builder: (_, __) => const AuthScreen()),
      GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
    ],
  );
});
