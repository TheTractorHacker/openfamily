import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'accent.dart';
import 'tokens.dart';
export 'accent.dart';
export 'tokens.dart';

/// Brand tokens for Orbitly.
///
/// Light is Ice (lime on blue-grey paper). Dark is Night (brighter lime on
/// charcoal). Lime is the action color — buttons and pins — not a wash.
abstract final class AppColors {
  /// Ice / light lime fill.
  static const Color accent = Color(0xFF8FD400);

  /// Night lime fill — a step brighter so it holds on charcoal.
  static const Color accentBright = Color(0xFFA3E635);

  /// Pressed / dark stop on the brand gradient.
  static const Color accentPressed = Color(0xFF78B400);

  /// Ink on a lime fill. White on lime fails AA.
  static const Color onAccent = Color(0xFF111827);

  /// Lime dark enough to use as a glyph or label on Ice paper (AA).
  static const Color accentInk = Color(0xFF3F6212);

  /// Second stop on brand washes (login, marks).
  static const Color spark = Color(0xFFC6E86A);

  /// Secondary / link / second-person pin on Ice.
  static const Color sky = Color(0xFF0284C7);

  /// Compat aliases — existing call sites keep compiling.
  static const Color purple = accent;
  static const Color purpleDark = accentPressed;
  static const Color pink = spark;

  static const Color statusGreen = Color(0xFF2ECC71);
  static const Color statusOrange = Color(0xFFFF9500);
  static const Color statusPurple = Color(0xFFAF52DE);
  static const Color accuracyBlue = Color(0xFF3B82F6);
  static const Color statusGrey = Color(0xFF8E8E93);
  static const Color statusRed = Color(0xFFFF3B30);
  static const Color sosRed = Color(0xFFE53935);
  static const Color sosIntenseRed = Color(0xFFD50000);
  static const Color starYellow = Color(0xFFFFC107);

  /// History trail + visit markers on the map. Deliberately NOT the brand
  /// lime: the accent sits on top of the OSM basemap's vegetation greens
  /// (#ADD19E/#CDEBB0), which made the day-detail trail invisible over parks
  /// (Rio de Janeiro regression). Deep violet holds on every basemap surface
  /// — greens, land #F2EFE9, water #AAD3DF, white roads — and is rendered
  /// over a white casing for busy urban tiles.
  static const Color historyTrail = Color(0xFF7C3AED);

  static const Color icePaper = Color(0xFFEEF2F6);
  static const Color iceSurface = Color(0xFFF8FAFC);
  static const Color iceInk = Color(0xFF111827);
  static const Color iceMuted = Color(0xFF3F5560);
  static const Color iceBorder = Color(0xFFC9D4DF);
  static const Color iceDot = Color(0x1F0F172A);

  static const Color nightPaper = Color(0xFF1C1E22);
  static const Color nightSurface = Color(0xFF2A2D33);
  static const Color nightInk = Color(0xFFF4F5F7);
  static const Color nightMuted = Color(0xFFC0C6CF);
  static const Color nightBorder = Color(0xFF3F444C);
  static const Color nightDot = Color(0x29FFFFFF);

  /// Light-only fallbacks for older hardcoded surfaces.
  static const Color surface = iceSurface;
  static const Color surfaceTint = icePaper;
  static const Color textMuted = iceMuted;
}

/// Extra brand colors that change with [ThemeData.brightness].
@immutable
class BrandTheme extends ThemeExtension<BrandTheme> {
  const BrandTheme({
    required this.paper,
    required this.sheet,
    required this.dot,
    required this.accent,
    required this.accentInk,
    required this.onAccent,
    required this.spark,
    this.accentPressed = AppColors.accentPressed,
  });

  static const BrandTheme ice = BrandTheme(
    paper: AppColors.icePaper,
    sheet: AppColors.iceSurface,
    dot: AppColors.iceDot,
    accent: AppColors.accent,
    accentInk: AppColors.accentInk,
    onAccent: AppColors.onAccent,
    spark: AppColors.spark,
  );

  static const BrandTheme night = BrandTheme(
    paper: AppColors.nightPaper,
    sheet: AppColors.nightSurface,
    dot: AppColors.nightDot,
    accent: AppColors.accentBright,
    accentInk: AppColors.accentBright,
    onAccent: AppColors.onAccent,
    spark: Color(0xFFD9F99D),
  );

  final Color paper;
  final Color sheet;
  final Color dot;
  final Color accent;
  /// Lime used as a glyph or label — darker on Ice, bright on Night.
  final Color accentInk;
  final Color onAccent;
  final Color spark;

  /// Dark stop of the brand gradient.
  final Color accentPressed;

  static BrandTheme of(BuildContext context) {
    return Theme.of(context).extension<BrandTheme>() ?? BrandTheme.ice;
  }

  @override
  BrandTheme copyWith({
    Color? paper,
    Color? sheet,
    Color? dot,
    Color? accent,
    Color? accentInk,
    Color? onAccent,
    Color? spark,
    Color? accentPressed,
  }) {
    return BrandTheme(
      paper: paper ?? this.paper,
      sheet: sheet ?? this.sheet,
      dot: dot ?? this.dot,
      accent: accent ?? this.accent,
      accentInk: accentInk ?? this.accentInk,
      onAccent: onAccent ?? this.onAccent,
      spark: spark ?? this.spark,
      accentPressed: accentPressed ?? this.accentPressed,
    );
  }

  @override
  BrandTheme lerp(ThemeExtension<BrandTheme>? other, double t) {
    if (other is! BrandTheme) return this;
    return BrandTheme(
      paper: Color.lerp(paper, other.paper, t) ?? paper,
      sheet: Color.lerp(sheet, other.sheet, t) ?? sheet,
      dot: Color.lerp(dot, other.dot, t) ?? dot,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      accentInk: Color.lerp(accentInk, other.accentInk, t) ?? accentInk,
      onAccent: Color.lerp(onAccent, other.onAccent, t) ?? onAccent,
      spark: Color.lerp(spark, other.spark, t) ?? spark,
      accentPressed:
          Color.lerp(accentPressed, other.accentPressed, t) ?? accentPressed,
    );
  }
}

/// Brand lime gradient. Stops follow the active [BrandTheme] when a context
/// is available; otherwise Ice.
abstract final class AppGradients {
  static const LinearGradient brand = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [AppColors.accentPressed, AppColors.accent, AppColors.spark],
  );

  static const LinearGradient softPurple = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [AppColors.icePaper, AppColors.iceSurface],
  );

  static LinearGradient brandOf(BuildContext context) {
    final BrandTheme brand = BrandTheme.of(context);
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [brand.accentPressed, brand.accent, brand.spark],
    );
  }
}

/// Transparent status and navigation bars (the app draws edge to edge) with
/// icon brightness matching the theme: dark icons on Ice, light on Night.
/// Contrast enforcement is off so the gesture bar stays fully transparent
/// instead of getting a translucent scrim.
SystemUiOverlayStyle systemOverlayFor(Brightness b) {
  final bool dark = b == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: dark ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness:
        dark ? Brightness.light : Brightness.dark,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarContrastEnforced: false,
  );
}

ThemeData buildAppTheme() => buildLightTheme();

ThemeData buildLightTheme({Color? accent}) {
  final BrandTheme brand = iceBrandFor(accent);
  return _buildTheme(
    brightness: Brightness.light,
    brand: brand,
    primary: brand.accent,
    seed: accent ?? AppColors.accent,
    surface: AppColors.iceSurface,
    paper: AppColors.icePaper,
    onSurface: AppColors.iceInk,
    muted: AppColors.iceMuted,
    overlay: systemOverlayFor(Brightness.light),
  );
}

ThemeData buildDarkTheme({Color? accent}) {
  final BrandTheme brand = nightBrandFor(accent);
  return _buildTheme(
    brightness: Brightness.dark,
    brand: brand,
    primary: brand.accent,
    seed: accent ?? AppColors.accent,
    surface: AppColors.nightSurface,
    paper: AppColors.nightPaper,
    onSurface: AppColors.nightInk,
    muted: AppColors.nightMuted,
    overlay: systemOverlayFor(Brightness.dark),
  );
}

ThemeData _buildTheme({
  required Brightness brightness,
  required BrandTheme brand,
  required Color primary,
  required Color seed,
  required Color surface,
  required Color paper,
  required Color onSurface,
  required Color muted,
  required SystemUiOverlayStyle overlay,
}) {
  final ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: brightness,
    primary: primary,
    onPrimary: brand.onAccent,
    secondary: AppColors.sky,
    surface: surface,
    onSurface: onSurface,
    onSurfaceVariant: muted,
  );

  return ThemeData(
    // One calm transition everywhere (the same fade-and-slide on every platform), so settings screens feel alike.
    pageTransitionsTheme: const PageTransitionsTheme(builders: <TargetPlatform, PageTransitionsBuilder>{
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
    }),
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: paper,
    extensions: <ThemeExtension<dynamic>>[brand],
    appBarTheme: AppBarTheme(
      backgroundColor: paper,
      foregroundColor: onSurface,
      elevation: 0,
      systemOverlayStyle: overlay,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: brand.sheet,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpace.lg,
        vertical: AppSpace.lg,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: muted.withValues(alpha: 0.45)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: muted.withValues(alpha: 0.45)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: brand.accentInk, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: const BorderSide(color: AppColors.sosRed, width: 1.5),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: const BorderSide(color: AppColors.sosRed, width: 2),
      ),
      floatingLabelStyle: TextStyle(
        color: brand.accentInk,
        fontWeight: FontWeight.w700,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(kMinTarget, kMinTarget),
        foregroundColor: brand.accentInk,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: primary,
        foregroundColor: brand.onAccent,
        minimumSize: const Size(64, kMinTarget),
        shape: const StadiumBorder(),
      ),
    ),
    cardTheme: CardThemeData(
      color: brand.sheet,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: muted.withValues(alpha: 0.3)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: brand.accentInk,
        minimumSize: const Size(64, kMinTarget),
        shape: const StadiumBorder(),
        side: BorderSide(color: muted.withValues(alpha: 0.5)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: brand.sheet,
      surfaceTintColor: Colors.transparent,
      indicatorColor: primary.withValues(alpha: 0.28),
      height: 68,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        return IconThemeData(
          size: 26,
          color: states.contains(WidgetState.selected) ? onSurface : muted,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        return TextStyle(
          fontSize: 12,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w800
              : FontWeight.w600,
          color: states.contains(WidgetState.selected) ? onSurface : muted,
        );
      }),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: brand.sheet,
      indicatorColor: primary.withValues(alpha: 0.28),
      selectedIconTheme: IconThemeData(size: 26, color: onSurface),
      unselectedIconTheme: IconThemeData(size: 26, color: muted),
      selectedLabelTextStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w800,
        color: onSurface,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: muted,
      ),
    ),
    // Material 3 draws a level-3 black shadow under every FAB. On Night
    // charcoal that shadow reads as a thick black ring around the lime
    // button, so the FAB stays flat: lime on paper already has the contrast.
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: primary,
      foregroundColor: brand.onAccent,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      disabledElevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: brand.accentInk,
      textColor: onSurface,
      titleTextStyle: TextStyle(
        color: onSurface,
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
      subtitleTextStyle: TextStyle(color: muted, fontSize: 14),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected)
            ? brand.onAccent
            : null;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected) ? primary : null;
      }),
    ),
  );
}


double _luminance(Color c) => c.computeLuminance();

/// WCAG contrast ratio between two opaque colors (1 to 21).
double contrastRatio(Color a, Color b) {
  final double la = _luminance(a), lb = _luminance(b);
  final double hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// [preferred] (a color the person picked or the theme accent) kept as close as
/// possible, but darkened or lightened until it reads on [background] with at
/// least [minContrast]. The accent is bright on dark screens, so text that sits
/// on a white badge over the map would otherwise be almost invisible.
Color readableInk(Color preferred, Color background, {double minContrast = 7}) {
  if (contrastRatio(preferred, background) >= minContrast) return preferred;
  final bool backgroundIsLight = background.computeLuminance() > 0.5;
  final Color target = backgroundIsLight ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  for (int i = 1; i <= 20; i++) {
    final Color c = Color.lerp(preferred, target, i / 20)!;
    if (contrastRatio(c, background) >= minContrast) return c;
  }
  return target;
}
