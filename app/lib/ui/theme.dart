import 'package:flutter/material.dart';

enum ZettelAccent {
  amber('Bernstein', Color(0xFFD98A16), Color(0xFFF0B429)),
  indigo('Indigo', Color(0xFF4F46E5), Color(0xFF818CF8)),
  sage('Salbei', Color(0xFF2E7D5B), Color(0xFF5CC896)),
  coral('Koralle', Color(0xFFD9534F), Color(0xFFF4827E)),
  cyan('Cyan', Color(0xFF0E7490), Color(0xFF38BDF8)),
  violet('Violett', Color(0xFF7C3AED), Color(0xFFA78BFA)),
  mono('Graphit', Color(0xFF3F3F46), Color(0xFFD4D4D8));

  final String label;
  final Color lightColor;
  final Color darkColor;

  const ZettelAccent(this.label, this.lightColor, this.darkColor);

  static ZettelAccent fromName(String? name) {
    return ZettelAccent.values.firstWhere(
      (e) => e.name == name,
      orElse: () => ZettelAccent.amber,
    );
  }
}

class ZettelTheme {
  static ThemeData light(ZettelAccent accent) {
    final primary = accent.lightColor;
    final primaryContainer = Color.lerp(primary, Colors.white, 0.84)!;
    final onPrimaryContainer = Color.lerp(primary, Colors.black, 0.6)!;

    final scheme = ColorScheme.light(
      primary: primary,
      onPrimary: Colors.white,
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      secondary: const Color(0xFF6B5D4D),
      onSecondary: Colors.white,
      surface: const Color(0xFFFAF9F6),
      onSurface: const Color(0xFF1E1C1A),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: const Color(0xFFF4F2ED),
      surfaceContainer: const Color(0xFFECE9E2),
      surfaceContainerHigh: const Color(0xFFE4E0D7),
      outlineVariant: const Color(0xFFDCD7CC),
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

  static ThemeData dark(ZettelAccent accent) {
    final primary = accent.darkColor;
    final onPrimary = accent == ZettelAccent.mono ? const Color(0xFF18181B) : const Color(0xFF1C1400);
    final primaryContainer = Color.lerp(primary, const Color(0xFF161618), 0.72)!;
    final onPrimaryContainer = Color.lerp(primary, Colors.white, 0.65)!;

    final scheme = ColorScheme.dark(
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      secondary: const Color(0xFFB5A999),
      onSecondary: const Color(0xFF1C1A17),
      surface: const Color(0xFF161618),
      onSurface: const Color(0xFFF2F0EC),
      surfaceContainerLowest: const Color(0xFF1C1C1E),
      surfaceContainerLow: const Color(0xFF222225),
      surfaceContainer: const Color(0xFF29292D),
      surfaceContainerHigh: const Color(0xFF333338),
      outlineVariant: const Color(0xFF38383E),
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
