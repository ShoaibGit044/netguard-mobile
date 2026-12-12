import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'models/app_settings.dart';
import 'router.dart';
import 'services/app_services.dart';
import 'theme.dart';
import 'widgets/ui_scale.dart';

class NetGuardApp extends StatefulWidget {
  final String? startupError;

  const NetGuardApp({super.key, this.startupError});

  @override
  State<NetGuardApp> createState() => _NetGuardAppState();
}

class _NetGuardAppState extends State<NetGuardApp> {
  GoRouter? router;

  @override
  void initState() {
    super.initState();
    // The router needs Firebase, so it is only made when Firebase started.
    if (widget.startupError == null) router = buildRouter();
  }

  @override
  void dispose() {
    router?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    GoRouter? activeRouter = router;
    if (activeRouter == null) {
      return MaterialApp(
        title: 'NetGuard Mobile',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        builder: (context, child) => UiScale(child: child ?? const SizedBox()),
        home: _StartupErrorScreen(message: widget.startupError ?? ''),
      );
    }
    // Rebuilds when the theme choice in Settings changes (saved with shared_preferences).
    return ValueListenableBuilder<AppSettings>(
      valueListenable: AppServices.settings,
      builder: (context, settings, _) => MaterialApp.router(
        title: 'NetGuard Mobile',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: themeModeFor(settings.theme.name),
        routerConfig: activeRouter,
        // larger windows (desktop browser) get the whole UI enlarged evenly
        builder: (context, child) => UiScale(child: child ?? const SizedBox()),
      ),
    );
  }
}

class _StartupErrorScreen extends StatelessWidget {
  final String message;

  const _StartupErrorScreen({required this.message});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.settings_suggest, size: 56),
              const SizedBox(height: 16),
              Text(message, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
