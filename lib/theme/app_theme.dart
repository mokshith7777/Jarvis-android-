import 'package:flutter/material.dart';
import '../services/settings_service.dart';

/// JARVIS PRO visual system: OLED black, reactor cyan, restrained crimson,
/// translucent navy surfaces and high-contrast command typography.
class AppTheme {
  AppTheme._();

  static const slate50 = Color(0xFFF3FAFC);
  static const slate100 = Color(0xFFE7F3F7);
  static const slate200 = Color(0xFFC8DDE5);
  static const slate300 = Color(0xFFA7C2CE);
  static const slate400 = Color(0xFF829EAD);
  static const slate500 = Color(0xFF5F7C8C);
  static const slate600 = Color(0xFF456171);
  static const slate700 = Color(0xFF263F50);
  static const slate800 = Color(0xFF102331);
  static const slate900 = Color(0xFF07131D);
  static const slate950 = Color(0xFF02070C);

  static const neonBlue = Color(0xFF00CFEA);
  static const neonBlueBright = Color(0xFF00E5FF);
  static const crimson = Color(0xFFFF315E);
  static const solarOrange = Color(0xFFFF6D3A);
  static const solarGold = Color(0xFFFFC15A);

  static const indigo = Color(0xFF00BFD8);
  static const indigoLight = Color(0xFF00E5FF);
  static const success = Color(0xFF41E6B0);
  static const danger = Color(0xFFFF426D);
  static const warning = Color(0xFFFFC15A);

  static const LinearGradient neonBlueGradient = LinearGradient(
    colors: [Color(0xFF006D82), Color(0xFF00BFD8), Color(0xFF65F1FF)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient ironManRedGoldGradient = LinearGradient(
    colors: [Color(0xFFFF315E), Color(0xFFFF6D3A), Color(0xFFFFC15A)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static ThemeData dark({JarvisAccentTheme accent = JarvisAccentTheme.red}) {
    final primary = switch (accent) {
      JarvisAccentTheme.red => crimson,
      JarvisAccentTheme.blue => neonBlueBright,
      JarvisAccentTheme.green => const Color(0xFF39F5A5),
    };
    final secondary = switch (accent) {
      JarvisAccentTheme.red => solarOrange,
      JarvisAccentTheme.blue => const Color(0xFF547BFF),
      JarvisAccentTheme.green => const Color(0xFFB6FF55),
    };
    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: Brightness.dark,
      surface: slate900,
    ).copyWith(
      primary: primary,
      onPrimary: slate950,
      secondary: secondary,
      onSecondary: Colors.white,
      surface: slate900,
      surfaceContainer: const Color(0xFF0B1A26),
      surfaceContainerHighest: slate800,
      onSurface: slate50,
      onSurfaceVariant: slate300,
      outline: slate700,
      error: danger,
    );
    return _base(scheme).copyWith(
      scaffoldBackgroundColor: slate950,
      cardColor: slate900,
      canvasColor: slate950,
      dialogTheme: DialogThemeData(
        backgroundColor: slate900,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: primary.withValues(alpha: .28)),
        ),
      ),
    );
  }

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: indigo,
      brightness: Brightness.light,
      surface: slate50,
    ).copyWith(
      primary: const Color(0xFF007E91),
      onPrimary: Colors.white,
      secondary: const Color(0xFFB51F49),
      surface: Colors.white,
      surfaceContainerHighest: slate100,
      onSurface: slate900,
      onSurfaceVariant: slate600,
      outline: slate300,
    );
    return _base(scheme).copyWith(
      scaffoldBackgroundColor: slate50,
      cardColor: Colors.white,
    );
  }

  static ThemeData _base(ColorScheme scheme) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        backgroundColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: .1,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surface,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: scheme.primary.withValues(alpha: .18)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outline.withValues(alpha: .55)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        side: BorderSide(color: scheme.outline.withValues(alpha: .5)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outline.withValues(alpha: .4),
        thickness: 1,
      ),
    );
  }
}
