import 'package:flutter/material.dart';

class AuraColors {
  static const background = Color(0xFF0B1326); // Deep midnight
  static const surface = Color(0xFF131B2E); // Card
  static const surfaceLow = Color(0xFF060E20);
  static const surfaceHigh = Color(0xFF1B2438);
  static const surfaceHighest = Color(0xFF2D3449);

  static const onSurface = Color(0xFFEAF0FF); // Main text
  static const onSurfaceVariant = Color(0xFF9AA6C2); // Secondary text
  static const outline = Color(0xFF6B7690);
  static const outlineVariant = Color(0xFF2A3450);

  // Protective cyan: AURA is on and you're safe
  static const cyan = Color(0xFF00E5FF);
  static const cyanDim = Color(0xFF00DAF3);
  static const cyanGlow = Color(0x3300E5FF);
  static const cyanSurface = Color(0xFF00363D);

  // Danger crimson
  static const crimson = Color(0xFFFF2A4D);
  static const crimsonGlow = Color(0x4DFF2A4D);
  static const crimsonContainer = Color(0xFF93000A);
  static const onCrimsonContainer = Color(0xFFFFDAD6);

  // Friendly status colours
  static const mint = Color(0xFF3DDC97); // done / delivered
  static const amber = Color(0xFFFFB547); // needs attention
}

/// Spacing and corner radii shared by every screen.
class AuraSpace {
  static const double xs = 4, sm = 8, md = 12, lg = 16, xl = 24, xxl = 32;
  static const double radius = 20, radiusSm = 14, pill = 999;
}

class AuraText {
  static const display = TextStyle(
    color: AuraColors.onSurface,
    fontSize: 28,
    fontWeight: FontWeight.w800,
    height: 1.15,
    letterSpacing: -0.5,
  );
  static const title = TextStyle(
    color: AuraColors.onSurface,
    fontSize: 20,
    fontWeight: FontWeight.w800,
    height: 1.2,
  );
  static const heading = TextStyle(
    color: AuraColors.onSurface,
    fontSize: 16,
    fontWeight: FontWeight.w700,
  );
  static const body = TextStyle(
    color: AuraColors.onSurfaceVariant,
    fontSize: 15,
    height: 1.45,
  );
  static const label = TextStyle(
    color: AuraColors.onSurfaceVariant,
    fontSize: 13,
    fontWeight: FontWeight.w600,
  );
}

class AuraTheme {
  static ThemeData get darkTheme {
    final base = ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      fontFamily: 'Inter',
    );
    return base.copyWith(
      scaffoldBackgroundColor: AuraColors.background,
      colorScheme: const ColorScheme.dark(
        surface: AuraColors.surface,
        primary: AuraColors.cyan,
        onPrimary: AuraColors.background,
        secondary: AuraColors.cyanDim,
        error: AuraColors.crimson,
        onSurface: AuraColors.onSurface,
      ),
      cardTheme: CardThemeData(
        color: AuraColors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AuraSpace.radius),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AuraColors.cyan,
          foregroundColor: AuraColors.background,
          minimumSize: const Size(0, 54),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraSpace.pill),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AuraColors.onSurface,
          minimumSize: const Size(0, 54),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraSpace.pill),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AuraColors.cyan,
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AuraColors.surfaceHigh,
        hintStyle: const TextStyle(color: AuraColors.outline),
        labelStyle: const TextStyle(color: AuraColors.onSurfaceVariant),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AuraSpace.radiusSm),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AuraSpace.radiusSm),
          borderSide: const BorderSide(color: AuraColors.cyan, width: 1.5),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AuraColors.surfaceHighest,
        contentTextStyle:
            const TextStyle(color: AuraColors.onSurface, fontSize: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AuraSpace.radiusSm),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AuraColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AuraColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AuraSpace.radius),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AuraColors.surfaceLow,
        indicatorColor: AuraColors.cyan.withValues(alpha: 0.14),
        height: 68,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: states.contains(WidgetState.selected)
                ? AuraColors.cyan
                : AuraColors.onSurfaceVariant,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? AuraColors.cyan
                : AuraColors.onSurfaceVariant,
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? AuraColors.background
              : AuraColors.onSurfaceVariant,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? AuraColors.cyan
              : AuraColors.surfaceHighest,
        ),
      ),
    );
  }
}
