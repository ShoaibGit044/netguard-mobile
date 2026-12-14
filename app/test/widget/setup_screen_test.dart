import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:netguard/models/app_settings.dart';
import 'package:netguard/screens/setup_screen.dart';
import 'package:netguard/services/app_services.dart';
import 'package:netguard/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget app() {
  GoRouter router = GoRouter(
    initialLocation: '/setup',
    routes: [
      GoRoute(path: '/setup', builder: (context, state) => const SetupScreen()),
      GoRoute(path: '/', builder: (context, state) => const Scaffold(body: Text('HOME'))),
      GoRoute(path: '/pair', builder: (context, state) => const Scaffold(body: Text('PAIR'))),
    ],
  );
  return MaterialApp.router(theme: buildTheme(Brightness.light), routerConfig: router);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppServices.settings.value = AppSettings.defaults;
  });

  testWidgets('offers the three setups', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    expect(find.text('Laptop over Wi-Fi'), findsOneWidget);
    expect(find.text('This phone (rooted)'), findsOneWidget);
    expect(find.text('Laptop browser'), findsOneWidget);
  });

  testWidgets('choosing "This phone" finishes the setup and connects to 127.0.0.1', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await tester.tap(find.text('This phone (rooted)'));
    await tester.pumpAndSettle();
    AppSettings s = AppServices.settings.value;
    expect(s.setupDone, isTrue);
    expect(s.setup, RunSetup.rootedPhone);
    expect(s.webSocketUri('T').host, '127.0.0.1');
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('choosing "Laptop over Wi-Fi" goes on to pairing', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await tester.tap(find.text('Laptop over Wi-Fi'));
    await tester.pumpAndSettle();
    expect(find.text('PAIR'), findsOneWidget);
    expect(AppServices.settings.value.setupDone, isFalse); // done only after pairing
    SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('netguard_setup'), 'laptop_wifi');
  });

  testWidgets('choosing "Laptop browser" uses 127.0.0.1 and opens the suggestions (v2.3)', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await tester.tap(find.text('Laptop browser'));
    await tester.pumpAndSettle();
    expect(find.text('PAIR'), findsOneWidget);
    AppSettings s = AppServices.settings.value;
    expect(s.setup, RunSetup.laptopBrowser);
    expect(s.webSocketUri('T').host, '127.0.0.1');
  });
}
