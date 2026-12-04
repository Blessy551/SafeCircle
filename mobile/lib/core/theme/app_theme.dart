import 'package:flutter/material.dart';

class AppTokens {
  static const Color butter = Color(0xFFFFE066);
  static const Color butterLight = Color(0xFFFFF8D6);
  static const Color sand = Color(0xFFF3E3CC);
  static const Color lightBrown = Color(0xFF96683F);
  static const Color lightGreen = Color(0xFFBFE3B4);
  static const Color forest = Color(0xFF1F5130);
  static const Color deepBrown = Color(0xFF3E2A1A);
  static const Color midBrown = Color(0xFF6B4A2F);
  static const Color sosRed = Color(0xFFB3261E);

  static const double cardRadius = 20.0;
  static const double outlineWidth = 2.0;
}

class AppTheme {
  static BoxDecoration cardDecoration({bool highContrast = false, Color? color}) {
    return BoxDecoration(
      color: color ?? AppTokens.sand,
      borderRadius: BorderRadius.circular(AppTokens.cardRadius),
      border: Border.all(
        color: AppTokens.deepBrown,
        width: AppTokens.outlineWidth,
      ),
      boxShadow: highContrast
          ? null
          : const [
              BoxShadow(
                color: AppTokens.lightBrown,
                offset: Offset(3, 3),
                blurRadius: 0,
              ),
            ],
    );
  }

  static ThemeData light({bool highContrast = false}) {
    final textColor = highContrast ? const Color(0xFF1A0F07) : AppTokens.deepBrown;
    final secondaryColor = highContrast ? textColor : AppTokens.midBrown;

    return ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: AppTokens.butterLight,
      colorScheme: ColorScheme(
        brightness: Brightness.light,
        primary: AppTokens.butter,
        onPrimary: textColor,
        secondary: AppTokens.sand,
        onSecondary: textColor,
        error: AppTokens.sosRed,
        onError: Colors.white,
        surface: AppTokens.butterLight,
        onSurface: textColor,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: AppTokens.butter,
        foregroundColor: textColor,
        elevation: 0,
        shape: Border(
          bottom: BorderSide(color: textColor, width: AppTokens.outlineWidth),
        ),
        titleTextStyle: TextStyle(
          fontFamily: 'Nunito',
          fontSize: 22,
          fontWeight: FontWeight.w800,
          color: textColor,
        ),
      ),
      textTheme: TextTheme(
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
          fontSize: 22,
          height: 1.4,
          fontWeight: FontWeight.w700,
          color: textColor,
        ),
        labelLarge: TextStyle(
          fontFamily: 'Nunito',
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: textColor,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTokens.butter,
          foregroundColor: textColor,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          shape: const StadiumBorder(
            side: BorderSide(color: AppTokens.deepBrown, width: 2),
          ),
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: AppTokens.sand,
          foregroundColor: textColor,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          side: const BorderSide(color: AppTokens.deepBrown, width: 2),
          shape: const StadiumBorder(),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        labelStyle: TextStyle(color: textColor, fontSize: 18, fontWeight: FontWeight.w600),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppTokens.deepBrown, width: 2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppTokens.deepBrown, width: 2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppTokens.deepBrown, width: 3),
        ),
      ),
    );
  }
}
