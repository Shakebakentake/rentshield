import 'package:flutter/material.dart';

/// Calm, high-trust palette: deep teal primary, warm neutral surfaces.
const kSeed = Color(0xFF1B5E52);

/// Width at which the shell switches from bottom NavigationBar to NavigationRail.
const kDesktopBreakpoint = 840.0;

ThemeData buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: kSeed, brightness: brightness);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    visualDensity: VisualDensity.standard,
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder(), isDense: true),
    chipTheme: const ChipThemeData(padding: EdgeInsets.symmetric(horizontal: 4)),
    listTileTheme: const ListTileThemeData(contentPadding: EdgeInsets.symmetric(horizontal: 12)),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// Traffic-light colours used by every Red/Amber/Green badge (readable in light & dark).
class RiskColors {
  static const red = Color(0xFFC62828);
  static const amber = Color(0xFFEF8F00);
  static const green = Color(0xFF2E7D32);
}
