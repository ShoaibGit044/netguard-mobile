import 'package:flutter/material.dart';

// NetGuard design system: one seed colour, a light and a dark theme
// (ColorScheme.fromSeed, Lab 13-14), and a few named colours every widget uses
// through `context.muted`, `context.good` ... (see AppColors below).

const Color seedColor = Color(0xFF0288D1); // network blue
const Color _darkPage = Color(0xFF0E1621);
const Color _darkCard = Color(0xFF16202D);

ThemeData buildTheme(Brightness brightness) {
  bool dark = brightness == Brightness.dark;
  ColorScheme scheme = ColorScheme.fromSeed(seedColor: seedColor, brightness: brightness);
  if (dark) {
    scheme = scheme.copyWith(
      primary: const Color(0xFF4FC3F7),
      surface: _darkCard,
      surfaceContainerHighest: const Color(0xFF1E2B3B),
    );
  }
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? _darkPage : const Color(0xFFF4F7FB),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? _darkPage : const Color(0xFFF4F7FB),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      color: dark ? _darkCard : Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: dark ? 0 : 1,
      shadowColor: Colors.black12,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      filled: true,
      fillColor: dark ? const Color(0xFF111B27) : Colors.white,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
  );
}

ThemeMode themeModeFor(String name) {
  switch (name) {
    case 'light':
      return ThemeMode.light;
    case 'dark':
      return ThemeMode.dark;
    default:
      return ThemeMode.system;
  }
}

// Named colours that work in both themes.
extension AppColors on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  Color get muted => colors.onSurfaceVariant; // secondary text, hints
  Color get soft => colors.onSurface.withOpacity(0.78); // labels a little weaker than body text
  Color get tableHeader => colors.surfaceContainerHighest; // header rows of tables
  Color get good => isDark ? const Color(0xFF69F0AE) : const Color(0xFF2E7D32);
  Color get warn => isDark ? const Color(0xFFFFC107) : const Color(0xFFB26A00);
  Color get bad => colors.error;
  Color get gridLine => colors.onSurface.withOpacity(0.12);
}
