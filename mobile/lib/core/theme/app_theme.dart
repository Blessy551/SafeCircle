import 'package:flutter/material.dart';

/// Navy, warm orange and soft mint, on a pale blue-grey page.
class AppTokens {
  static const Color background = Color(0xFFEAF2F2);
  static const Color surface = Colors.white;
  static const Color navy = Color(0xFF1F3A5F);
  static const Color accent = Color(0xFFF5A341);
  static const Color accentSoft = Color(0xFFFDE6C4);
  static const Color mint = Color(0xFFD3EAE7);
  static const Color mintDeep = Color(0xFFB2D8D3);
  static const Color ink = Color(0xFF15263C);
  static const Color inkMuted = Color(0xFF55667A);
  static const Color line = Color(0xFFD5E2E4);
  static const Color shadow = Color(0x1A1F3A5F);
  static const Color sosRed = Color(0xFFB3261E);

  /// Confirmations only: "I'm safe" and "I've arrived". White text, 5.4:1.
  static const Color safeGreen = Color(0xFF2E7D57);
  static const Color safeGreenSoft = Color(0xFFDDEFE5);

  static const double cardRadius = 24.0;
  static const double outlineWidth = 1.5;
}

class AppTheme {
  static BoxDecoration cardDecoration({bool highContrast = false, Color? color}) {
    return BoxDecoration(
      color: color ?? AppTokens.surface,
      borderRadius: BorderRadius.circular(AppTokens.cardRadius),
      border: highContrast ? Border.all(color: AppTokens.ink, width: 2) : null,
      boxShadow: highContrast
          ? null
          : const [
              BoxShadow(color: AppTokens.shadow, offset: Offset(0, 8), blurRadius: 24),
            ],
    );
  }

  /// The dark navy hero card used at the top of a screen.
  static BoxDecoration heroDecoration() {
    return BoxDecoration(
      color: AppTokens.navy,
      borderRadius: BorderRadius.circular(AppTokens.cardRadius),
      boxShadow: const [
        BoxShadow(color: AppTokens.shadow, offset: Offset(0, 10), blurRadius: 28),
      ],
    );
  }

  /// [compact] is the phone layout (below 600 px): smaller headings, same body size.
  static ThemeData light({bool highContrast = false, bool compact = false}) {
    final textColor = highContrast ? Colors.black : AppTokens.ink;
    final secondaryColor = highContrast ? textColor : AppTokens.inkMuted;
    const pill = StadiumBorder();

    return ThemeData(
      useMaterial3: true,
      // Web on a desktop OS would otherwise pick compact density and 40 px
      // targets; keep every control at least 48 x 48.
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      scaffoldBackgroundColor: AppTokens.background,
      fontFamily: 'Nunito',
      colorScheme: ColorScheme(
        brightness: Brightness.light,
        primary: AppTokens.navy,
        onPrimary: Colors.white,
        secondary: AppTokens.accent,
        onSecondary: AppTokens.ink,
        error: AppTokens.sosRed,
        onError: Colors.white,
        surface: AppTokens.background,
        onSurface: textColor,
      ),
      appBarTheme: AppBarTheme(
        toolbarHeight: compact ? 52 : 56,
        backgroundColor: AppTokens.background,
        foregroundColor: textColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'Nunito',
          fontSize: compact ? 18 : 22,
          fontWeight: FontWeight.w800,
          color: textColor,
        ),
      ),
      textTheme: TextTheme(
        headlineMedium: TextStyle(
          fontFamily: 'Nunito',
          fontSize: compact ? 24 : 28,
          height: 1.25,
          fontWeight: FontWeight.w800,
          color: textColor,
        ),
        bodyLarge: TextStyle(
          fontFamily: 'Atkinson Hyperlegible',
          fontSize: 16,
          height: 1.5,
          color: textColor,
        ),
        bodyMedium: TextStyle(
          fontFamily: 'Atkinson Hyperlegible',
          fontSize: 16,
          height: 1.5,
          color: secondaryColor,
        ),
        titleLarge: TextStyle(
          fontFamily: 'Nunito',
          fontSize: compact ? 18 : 20,
          height: 1.35,
          fontWeight: FontWeight.w800,
          color: textColor,
        ),
        titleMedium: TextStyle(
          fontFamily: 'Nunito',
          fontSize: 17,
          height: 1.3,
          fontWeight: FontWeight.w800,
          color: textColor,
        ),
        labelLarge: TextStyle(
          fontFamily: 'Nunito',
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: textColor,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      cardTheme: CardThemeData(
        color: AppTokens.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.cardRadius)),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTokens.accent,
          foregroundColor: AppTokens.ink,
          minimumSize: const Size(48, 52),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          shape: highContrast
              ? const StadiumBorder(side: BorderSide(color: Colors.black, width: 2))
              : pill,
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: AppTokens.surface,
          foregroundColor: textColor,
          minimumSize: const Size(48, 52),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          side: BorderSide(
            color: highContrast ? Colors.black : AppTokens.line,
            width: highContrast ? 2 : 1.5,
          ),
          shape: pill,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppTokens.surface,
        selectedColor: AppTokens.mintDeep,
        side: const BorderSide(color: AppTokens.line),
        shape: const StadiumBorder(),
        labelStyle: TextStyle(color: textColor, fontWeight: FontWeight.w700),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppTokens.surface,
        labelStyle: TextStyle(color: secondaryColor, fontSize: 16, fontWeight: FontWeight.w600),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppTokens.line, width: 1.5),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(
            color: highContrast ? Colors.black : AppTokens.line,
            width: highContrast ? 2 : 1.5,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppTokens.navy, width: 2),
        ),
        // Red is for SOS only, so field errors use ink text and an amber edge.
        errorStyle: const TextStyle(color: AppTokens.ink, fontSize: 14, fontWeight: FontWeight.w700),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppTokens.accent, width: 2),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppTokens.accent, width: 2.5),
        ),
      ),
    );
  }
}
