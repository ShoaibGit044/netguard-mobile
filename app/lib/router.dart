import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'models/packet_row.dart';
import 'screens/alerts_page.dart';
import 'screens/app_shell.dart';
import 'screens/chart_pages.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/packet_detail_screen.dart';
import 'screens/packets_page.dart';
import 'screens/pair_screen.dart';
import 'screens/register_screen.dart';
import 'screens/registered_users_screen.dart';
import 'screens/session_detail_screen.dart';
import 'screens/sessions_page.dart';
import 'screens/settings_screen.dart';
import 'screens/setup_screen.dart';
import 'screens/talkers_page.dart';
import 'services/app_services.dart';

// Tells go_router to check the redirect again whenever the user signs in or out.
class _AuthRefresh extends ChangeNotifier {
  late final StreamSubscription<dynamic> _subscription;

  _AuthRefresh(Stream<dynamic> stream) {
    _subscription = stream.listen((_) => notifyListeners());
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}

Page<void> _page(Widget child) => NoTransitionPage<void>(child: child);

// All the screens of the app:
//   /login /register          when nobody is signed in
//   inside the shell (header + footer): /  /throughput  /protocols  /talkers
//                                       /packets  /heatmap  /topology  /alerts  /sessions
//   full screens pushed on top: /settings  /users  /packet/:no  /sessions/:id
//   first run after login: /setup (pick one of the three setups) then /pair (setup 2)
GoRouter buildRouter() {
  return GoRouter(
    initialLocation: '/',
    // check the redirect again when the user signs in/out or finishes the setup
    refreshListenable: Listenable.merge([_AuthRefresh(AppServices.auth.authChanges), AppServices.settings]),
    redirect: (context, state) {
      bool signedIn = AppServices.auth.currentUser != null;
      String path = state.matchedLocation;
      bool onAuthPage = path == '/login' || path == '/register';
      bool onSetupPage = path == '/setup' || path == '/pair';
      if (!signedIn) return onAuthPage ? null : '/login';
      if (!AppServices.settings.value.setupDone) return onSetupPage ? null : '/setup';
      if (onAuthPage) return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(path: '/register', builder: (context, state) => const RegisterScreen()),
      GoRoute(path: '/setup', builder: (context, state) => const SetupScreen()),
      GoRoute(path: '/pair', builder: (context, state) => const PairScreen()),
      GoRoute(path: '/settings', builder: (context, state) => const SettingsScreen()),
      GoRoute(path: '/users', builder: (context, state) => const RegisteredUsersScreen()),
      GoRoute(
        path: '/sessions/:id',
        builder: (context, state) => SessionDetailScreen(id: state.pathParameters['id'] ?? ''),
      ),
      GoRoute(
        path: '/packet/:no',
        builder: (context, state) => PacketDetailScreen(
          no: int.tryParse(state.pathParameters['no'] ?? '') ?? 0,
          packet: state.extra is PacketRow ? state.extra as PacketRow : null,
        ),
      ),
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/', pageBuilder: (context, state) => _page(const HomeScreen())),
          GoRoute(path: '/throughput', pageBuilder: (context, state) => _page(const ThroughputPage())),
          GoRoute(path: '/protocols', pageBuilder: (context, state) => _page(const ProtocolsPage())),
          GoRoute(path: '/talkers', pageBuilder: (context, state) => _page(const TalkersPage())),
          GoRoute(path: '/packets', pageBuilder: (context, state) => _page(const PacketsPage())),
          GoRoute(path: '/heatmap', pageBuilder: (context, state) => _page(const HeatmapPage())),
          GoRoute(path: '/topology', pageBuilder: (context, state) => _page(const TopologyPage())),
          GoRoute(path: '/alerts', pageBuilder: (context, state) => _page(const AlertsPage())),
          GoRoute(path: '/sessions', pageBuilder: (context, state) => _page(const SessionsPage())),
        ],
      ),
    ],
  );
}
