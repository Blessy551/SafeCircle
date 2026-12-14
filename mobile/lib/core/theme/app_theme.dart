import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// The Safe Circle palette: calm when nothing is wrong, loud when it is.
/// Four quiet colours carry the whole app (Space Cadet, Slate Gray, Tan, Coffee) on a
/// warm cream page; Caput Mortuum is held back for SOS alone. Old token names stay so
/// every screen keeps working.
class AppTokens {
  static const Color background = Color(0xFFF6F1EA);
  static const Color surface = Colors.white;

  /// Space Cadet: primary dark surface, navigation bar, primary buttons, key hero cards.
  static const Color navy = Color(0xFF25344F);
  static const Color navyLight = Color(0xFF334668);

  /// Tan: warm primary CTAs ("Start a trip", "See on map"), active highlights, progress.
  static const Color accent = Color(0xFFD5B893);
  static const Color accentLight = Color(0xFFE3CCB0);
  static const Color accentSoft = Color(0xFFF3E8D8);

  /// Darker warm bronze for outlines and field errors, readable on white and cream.
  static const Color accentDeep = Color(0xFF8C683D);

  /// Slate Gray: secondary text, quiet tiles, route/map accents, secondary hero cards.
  static const Color sky = Color(0xFF617891);
  static const Color skyDeep = Color(0xFF4B6078);
  static const Color skyLight = Color(0xFF7B90A6);
  static const Color skySoft = Color(0xFFEAEFF4);

  /// Coffee: warm earth tone for people, avatars, and secondary accents.
  static const Color coffee = Color(0xFF6F4D38);
  static const Color lilac = Color(0xFF6F4D38);
  static const Color forestLight = Color(0xFF845E47);
  static const Color lilacSoft = Color(0xFFEFE6DF);
  static const Color yellowSoft = Color(0xFFF3E8D8);

  /// Warm sand/cream for the landing hero.
  static const Color aqua = Color(0xFFEBE2D5);
  static const Color aquaLight = Color(0xFFF3ECE2);

  /// Labels on the Space Cadet bottom bar.
  static const Color onNavyFaint = Color(0xFFB8C4D4);

  /// Warm sand tints for soft note cards and active indicators.
  static const Color mint = Color(0xFFEBE4D8);
  static const Color mintDeep = Color(0xFFD5B893);
  static const Color mist = Color(0xFFD6CEC2);
  static const Color mistSoft = Color(0xFFEDE7DD);

  /// Secondary text on dark cards.
  static const Color onNavyMuted = Color(0xFFD0D9E4);
  static const Color ink = Color(0xFF1F2A3D);
  static const Color inkMuted = Color(0xFF5A6778);
  static const Color line = Color(0xFFE2DAD0);
  static const Color shadow = Color(0x1425344F);

  /// Caput Mortuum: held back for SOS alone so dark red on screen always means help.
  static const Color sosRed = Color(0xFF632024);
  static const Color sosDeep = Color(0xFF4B1619);
  static const Color sosCoral = Color(0xFF8C353A);
  static const Color sosSoft = Color(0xFFF5E9E9);

  /// Confirmations: "I have arrived" and "I am safe" use Space Cadet.
  static const Color safeGreen = Color(0xFF25344F);
  static const Color safeGreenSoft = Color(0xFFEAEFF4);

  static const double cardRadius = 18.0;
  static const double fieldRadius = 12.0;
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
        HeroTone.green => (AppTokens.skyDeep, AppTokens.sky),
        HeroTone.blue => (AppTokens.navy, AppTokens.skyDeep),
        HeroTone.amber => (AppTokens.accent, AppTokens.accentLight),
        HeroTone.crimson => (AppTokens.sosRed, AppTokens.sosDeep),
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
