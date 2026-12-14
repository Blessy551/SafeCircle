import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// The Safe Circle palette from the Figma design: deep teal leads, with forest green,
/// royal blue and amber title cards on a pale cool page. Crimson is for SOS and
/// Call 112 only. Old token names stay so every screen keeps working.
class AppTokens {
  static const Color background = Color(0xFFF3F7F8);
  static const Color surface = Colors.white;

  /// Deep teal: primary buttons, the bottom bar, most title cards.
  static const Color navy = Color(0xFF0A2D38);
  static const Color navyLight = Color(0xFF0C4854);

  /// Amber: Get started, Start trip, the Settings card.
  static const Color accent = Color(0xFFFCC46C);
  static const Color accentLight = Color(0xFFFCD89C);
  static const Color accentSoft = Color(0xFFFEF0D6);

  /// Darker amber for outlines and field errors, readable on white (3.6:1).
  static const Color accentDeep = Color(0xFFA8741A);

  /// Royal blue: account, places, check-in and fake call tiles.
  static const Color sky = Color(0xFF164C82);
  static const Color skyDeep = Color(0xFF164C82);
  static const Color skyLight = Color(0xFF23518D);
  static const Color skySoft = Color(0xFFE3ECF6);

  /// Forest green: live trip, safe PIN, Following.
  static const Color lilac = Color(0xFF085440);
  static const Color forestLight = Color(0xFF0A6050);
  static const Color lilacSoft = Color(0xFFDDEEE7);
  static const Color yellowSoft = Color(0xFFFEF0D6);

  /// Aqua for the landing hero.
  static const Color aqua = Color(0xFFACE4E8);
  static const Color aquaLight = Color(0xFFA8ECE2);

  /// Labels on the bottom bar.
  static const Color onNavyFaint = Color(0xFFB9CDD0);

  /// Mint: soft note cards and the selected tab.
  static const Color mint = Color(0xFFE0ECEA);
  static const Color mintDeep = Color(0xFFBAECE2);
  static const Color mist = Color(0xFFCBD5D8);
  static const Color mistSoft = Color(0xFFE6ECEE);

  /// Secondary text on dark cards.
  static const Color onNavyMuted = Color(0xFFC4D6D9);
  static const Color ink = Color(0xFF0A2D38);
  static const Color inkMuted = Color(0xFF55676D);
  static const Color line = Color(0xFFD8E1E3);
  static const Color shadow = Color(0x140A2D38);

  /// Crimson SOS fill with white text (7.6:1). [sosCoral] is a lighter crimson for halos.
  static const Color sosRed = Color(0xFFA01C36);
  static const Color sosDeep = Color(0xFF841828);
  static const Color sosCoral = Color(0xFFC8455A);
  static const Color sosSoft = Color(0xFFFCF0F0);

  /// Confirmations: "I'm safe" and "I've arrived".
  static const Color safeGreen = Color(0xFF085440);
  static const Color safeGreenSoft = Color(0xFFDDEEE7);

  static const double cardRadius = 16.0;
  static const double fieldRadius = 10.0;
  static const double outlineWidth = 1.5;
}

/// Fraunces for large titles, Inter for everything else. Fetched once by google_fonts and
/// cached on the device; until then the platform font stands in.
class AppFonts {
  static TextStyle display(TextStyle style) => GoogleFonts.fraunces(textStyle: style);
  static TextStyle heading(TextStyle style) => GoogleFonts.inter(textStyle: style);
  static TextStyle body(TextStyle style) => GoogleFonts.inter(textStyle: style);
}

/// The colour families a title card can take.
enum HeroTone { teal, green, blue, amber, crimson, aqua }

class AppTheme {
  static BoxDecoration cardDecoration({bool highContrast = false, Color? color}) {
    return BoxDecoration(
      color: color ?? AppTokens.surface,
      borderRadius: BorderRadius.circular(AppTokens.cardRadius),
      border: Border.all(color: highContrast ? AppTokens.ink : AppTokens.line, width: highContrast ? 2 : 1),
    );
  }

  static (Color, Color) heroColours(HeroTone tone) => switch (tone) {
        HeroTone.teal => (AppTokens.navy, AppTokens.navyLight),
        HeroTone.green => (const Color(0xFF084834), AppTokens.forestLight),
        HeroTone.blue => (const Color(0xFF183870), AppTokens.skyLight),
        HeroTone.amber => (AppTokens.accent, AppTokens.accentLight),
        HeroTone.crimson => (AppTokens.sosDeep, const Color(0xFF9C2034)),
        HeroTone.aqua => (AppTokens.aqua, AppTokens.aquaLight),
      };

  /// True when the card is light, so its text is ink rather than white.
  static bool heroIsLight(HeroTone tone) => tone == HeroTone.amber || tone == HeroTone.aqua;

  /// The coloured title card at the top of a screen.
  static BoxDecoration heroDecoration([HeroTone tone = HeroTone.teal]) {
    final (from, to) = heroColours(tone);
    return BoxDecoration(
      color: from,
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [from, to]),
      borderRadius: BorderRadius.circular(AppTokens.cardRadius),
    );
  }

  /// [compact] is the phone layout (below 600 px): smaller headings, same body size.
  static ThemeData light({bool highContrast = false, bool compact = false}) {
    final textColor = highContrast ? Colors.black : AppTokens.ink;
    final secondaryColor = highContrast ? textColor : AppTokens.inkMuted;
    final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.fieldRadius));

    return ThemeData(
      useMaterial3: true,
      // Web on a desktop OS would otherwise pick compact density and 40 px
      // targets; keep every control at least 48 x 48.
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      scaffoldBackgroundColor: AppTokens.background,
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
        titleTextStyle: AppFonts.heading(TextStyle(
          fontSize: compact ? 17 : 20,
          fontWeight: FontWeight.w700,
          color: textColor,
        )),
      ),
      textTheme: TextTheme(
        headlineMedium: AppFonts.display(TextStyle(
          fontSize: compact ? 30 : 34,
          height: 1.1,
          fontWeight: FontWeight.w600,
          color: textColor,
        )),
        bodyLarge: AppFonts.body(TextStyle(
          fontSize: 15,
          height: 1.5,
          color: textColor,
        )),
        bodyMedium: AppFonts.body(TextStyle(
          fontSize: 15,
          height: 1.5,
          color: secondaryColor,
        )),
        titleLarge: AppFonts.heading(TextStyle(
          fontSize: compact ? 17 : 19,
          height: 1.35,
          fontWeight: FontWeight.w700,
          color: textColor,
        )),
        titleMedium: AppFonts.heading(TextStyle(
          fontSize: 15,
          height: 1.3,
          fontWeight: FontWeight.w700,
          color: textColor,
        )),
        labelLarge: AppFonts.heading(TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: textColor,
        )),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: AppTokens.navy,
          textStyle: AppFonts.heading(const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        ),
      ),
      cardTheme: CardThemeData(
        color: AppTokens.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.cardRadius)),
      ),
      // Primary actions are deep teal blocks, as in the design.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTokens.navy,
          foregroundColor: Colors.white,
          disabledBackgroundColor: AppTokens.mist,
          minimumSize: const Size(48, 50),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: AppFonts.heading(const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          shape: highContrast
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
                  side: const BorderSide(color: Colors.black, width: 2),
                )
              : rounded,
          elevation: 0,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppTokens.navy,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 50),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: AppFonts.heading(const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          shape: rounded,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: AppTokens.surface,
          foregroundColor: textColor,
          minimumSize: const Size(48, 50),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: AppFonts.heading(const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          side: BorderSide(
            color: highContrast ? Colors.black : AppTokens.line,
            width: highContrast ? 2 : 1,
          ),
          shape: rounded,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppTokens.surface,
        selectedColor: AppTokens.sky,
        checkmarkColor: Colors.white,
        side: const BorderSide(color: AppTokens.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        labelStyle: AppFonts.heading(TextStyle(color: textColor, fontSize: 13, fontWeight: FontWeight.w600)),
        secondaryLabelStyle: AppFonts.heading(const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppTokens.navy,
        contentTextStyle: AppFonts.body(const TextStyle(color: Colors.white, fontSize: 16)),
        actionTextColor: AppTokens.accent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppTokens.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.cardRadius)),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppTokens.navy,
        linearTrackColor: AppTokens.mistSoft,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? Colors.white : AppTokens.inkMuted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? AppTokens.lilac : AppTokens.mistSoft,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? AppTokens.lilac : AppTokens.mist,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppTokens.surface,
        labelStyle: TextStyle(color: secondaryColor, fontSize: 15, fontWeight: FontWeight.w500),
        floatingLabelStyle: const TextStyle(color: AppTokens.ink, fontSize: 15, fontWeight: FontWeight.w700),
        hintStyle: const TextStyle(color: AppTokens.inkMuted, fontSize: 14),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
          borderSide: const BorderSide(color: AppTokens.line, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
          borderSide: BorderSide(
            color: highContrast ? Colors.black : AppTokens.line,
            width: highContrast ? 2 : 1,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
          borderSide: const BorderSide(color: AppTokens.navy, width: 2),
        ),
        // Red is for SOS only, so field errors use ink text and a deep yellow edge.
        errorStyle: const TextStyle(color: AppTokens.ink, fontSize: 14, fontWeight: FontWeight.w700),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
          borderSide: const BorderSide(color: AppTokens.accentDeep, width: 2),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
          borderSide: const BorderSide(color: AppTokens.accentDeep, width: 2.5),
        ),
      ),
    );
  }
}
