import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/theme.dart';

void main() {
  test('both themes build and keep their brightness', () {
    expect(buildTheme(Brightness.light).brightness, Brightness.light);
    expect(buildTheme(Brightness.dark).brightness, Brightness.dark);
  });

  test('theme choice names map to theme modes', () {
    expect(themeModeFor('light'), ThemeMode.light);
    expect(themeModeFor('dark'), ThemeMode.dark);
    expect(themeModeFor('system'), ThemeMode.system);
    expect(themeModeFor('junk'), ThemeMode.system);
  });

  testWidgets('named colours differ between light and dark', (tester) async {
    late Color lightGood;
    late Color darkGood;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(builder: (context) {
        lightGood = context.good;
        return const SizedBox();
      }),
    ));
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: Builder(builder: (context) {
        darkGood = context.good;
        return const SizedBox();
      }),
    ));
    await tester.pumpAndSettle(); // MaterialApp animates from the old theme to the new one
    expect(lightGood == darkGood, isFalse);
  });
}
