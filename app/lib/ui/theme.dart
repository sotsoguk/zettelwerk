import 'package:flutter/material.dart';

class ZettelTheme {
  // Apple-Notes-inspired warm amber accent
  static const Color accentLight = Color(0xFFD98A16);
  static const Color accentDark = Color(0xFFF0B429);

  static ThemeData light() {
    const scheme = ColorScheme.light(
      primary: accentLight,
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFFFF1D6),
      onPrimaryContainer: Color(0xFF472A00),
      secondary: Color(0xFF6B5D4D),
      onSecondary: Colors.white,
      surface: Color(0xFFFAF9F6),
      onSurface: Color(0xFF1E1C1A),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF4F2ED),
      surfaceContainer: Color(0xFFECE9E2),
      surfaceContainerHigh: Color(0xFFE4E0D7),
      outlineVariant: Color(0xFFDCD7CC),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      dividerColor: scheme.outlineVariant,
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFFFAF9F6),
        foregroundColor: Color(0xFF1E1C1A),
        elevation: 0,
        scrolledUnderElevation: 0.5,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: InputBorder.none,
      ),
    );
  }

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: accentDark,
      onPrimary: Color(0xFF281800),
      primaryContainer: Color(0xFF4A3408),
      onPrimaryContainer: Color(0xFFFFE5A8),
      secondary: Color(0xFFB5A999),
      onSecondary: Color(0xFF1C1A17),
      surface: Color(0xFF161618),
      onSurface: Color(0xFFF2F0EC),
      surfaceContainerLowest: Color(0xFF1C1C1E),
      surfaceContainerLow: Color(0xFF222225),
      surfaceContainer: Color(0xFF29292D),
      surfaceContainerHigh: Color(0xFF333338),
      outlineVariant: Color(0xFF38383E),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      dividerColor: scheme.outlineVariant,
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF161618),
        foregroundColor: Color(0xFFF2F0EC),
        elevation: 0,
        scrolledUnderElevation: 0.5,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: InputBorder.none,
      ),
    );
  }
}
