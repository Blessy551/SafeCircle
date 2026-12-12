import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Deep teal-navy leads, sunny yellow for actions, sky blue for tiles and
/// highlights, a soft lilac as a third tint, on a pale lavender page. Coral fills
/// SOS and also marks avatars, pins and the unread dot, as in the Figma refresh.
class AppTokens {
  static const Color background = Color(0xFFF3F0F7);
  static const Color surface = Colors.white;
  static const Color navy = Color(0xFF193540);
  static const Color accent = Color(0xFFF8CF5D);
  static const Color accentSoft = Color(0xFFFDF1CC);

  /// Darker yellow for outlines and field errors; 3.8:1 on white, where the
  /// bright accent would be too faint to see.
  static const Color accentDeep = Color(0xFFA87A12);
  static const Color sky = Color(0xFF4FB3E4);

  /// Darker sky for small labels and links on white (4.6:1).
  static const Color skyDeep = Color(0xFF2B7699);
  static const Color skySoft = Color(0xFFE4F4FC);
  static const Color lilac = Color(0xFFA48AD3);
  static const Color lilacSoft = Color(0xFFEFEAF7);
  static const Color yellowSoft = Color(0xFFFFF4CF);

  /// Labels on the navy bottom bar.
  static const Color onNavyFaint = Color(0xFF9DB3BB);

  /// Sky tints. The names stay from the first palette so every screen keeps working.
  static const Color mint = Color(0xFFDDF0FA);
  static const Color mintDeep = Color(0xFFB9E0F4);
  static const Color mist = Color(0xFFCCCEDA);
  static const Color mistSoft = Color(0xFFE6E7EE);
  /// Secondary text on navy cards.
  static const Color onNavyMuted = Color(0xFFCADCE3);
  static const Color ink = Color(0xFF132A33);
  static const Color inkMuted = Color(0xFF4E6169);
  static const Color line = Color(0xFFD9DBE4);
  static const Color shadow = Color(0x1A193540);

  /// SOS fill with white text (4.7:1). [sosCoral] is the palette coral, for SOS rings and halos.
  static const Color sosRed = Color(0xFFC8473A);
  static const Color sosCoral = Color(0xFFEB6C5D);

  /// Confirmations only: "I'm safe" and "I've arrived". White text, 5.0:1.
  static const Color safeGreen = Color(0xFF2E7D57);
  static const Color safeGreenSoft = Color(0xFFDDEFE5);

  static const double cardRadius = 24.0;
  static const double outlineWidth = 1.5;
}

/// Nunito for headings, Atkinson Hyperlegible for body. Fetched once by google_fonts and
/// cached on the device; until then the platform font stands in.
class AppFonts {
  static TextStyle heading(TextStyle style) => GoogleFonts.nunito(textStyle: style);
  static TextStyle body(TextStyle style) => GoogleFonts.atkinsonHyperlegible(textStyle: style);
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
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: [0, 0.58, 1],
        colors: [AppTokens.navy, Color(0xFF235263), Color(0xFF2C6980)],
      ),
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
          fontSize: compact ? 18 : 22,
          fontWeight: FontWeight.w800,
          color: textColor,
        )),
      ),
      textTheme: TextTheme(
        headlineMedium: AppFonts.heading(TextStyle(
          fontSize: compact ? 24 : 28,
          height: 1.25,
          fontWeight: FontWeight.w800,
          color: textColor,
        )),
        bodyLarge: AppFonts.body(TextStyle(
          fontSize: 16,
          height: 1.5,
          color: textColor,
        )),
        bodyMedium: AppFonts.body(TextStyle(
          fontSize: 16,
          height: 1.5,
          color: secondaryColor,
        )),
        titleLarge: AppFonts.heading(TextStyle(
          fontSize: compact ? 18 : 20,
          height: 1.35,
          fontWeight: FontWeight.w800,
          color: textColor,
        )),
        titleMedium: AppFonts.heading(TextStyle(
          fontSize: 17,
          height: 1.3,
          fontWeight: FontWeight.w800,
          color: textColor,
        )),
        labelLarge: AppFonts.heading(TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: textColor,
        )),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: AppTokens.navy,
          textStyle: AppFonts.heading(const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ),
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
          textStyle: AppFonts.heading(const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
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
          textStyle: AppFonts.heading(const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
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
        labelStyle: AppFonts.heading(TextStyle(color: textColor, fontWeight: FontWeight.w700)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppTokens.navy,
        contentTextStyle: AppFonts.body(const TextStyle(color: Colors.white, fontSize: 16)),
        actionTextColor: AppTokens.accent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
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
          (states) => states.contains(WidgetState.selected) ? AppTokens.navy : AppTokens.inkMuted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? AppTokens.accent : AppTokens.mistSoft,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? AppTokens.accentDeep : AppTokens.mist,
        ),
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
        // Red is for SOS only, so field errors use ink text and a deep yellow edge.
        errorStyle: const TextStyle(color: AppTokens.ink, fontSize: 14, fontWeight: FontWeight.w700),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppTokens.accentDeep, width: 2),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppTokens.accentDeep, width: 2.5),
        ),
      ),
    );
  }
}
