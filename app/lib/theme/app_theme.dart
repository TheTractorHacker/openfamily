import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'accent.dart';
import 'ds_colors.dart';
import 'orb_icons.dart';
import 'tokens.dart';
export 'accent.dart';
export 'ds_colors.dart';
export 'orb_icons.dart';
export 'tokens.dart';

/// Brand tokens for Orbitly.
///
/// Dark is the approved mockup palette (near-black page, #171717 cards, bright lime);
/// light keeps the same roles on near-white paper. Lime is the action color, buttons
/// and pins, not a wash. New code takes its colours from [DsColors]; the constants here
/// serve map drawing, watch / widget snapshots and older call sites.
abstract final class AppColors {
  /// Ice / light lime fill.
  static const Color accent = Color(0xFF8FD400);

  /// Night lime fill — a step brighter so it holds on charcoal.
  static const Color accentBright = Color(0xFFA3E635);

  /// Pressed / dark stop on the brand gradient.
  static const Color accentPressed = Color(0xFF78B400);

  /// Ink on a lime fill. White on lime fails AA.
  static const Color onAccent = Color(0xFF0A0A0A);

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
  static const Color sosRed = Color(0xFFDC2626);
  static const Color sosIntenseRed = Color(0xFFD50000);
  static const Color starYellow = Color(0xFFFFC107);

  /// History trail + visit markers on the map. Deliberately NOT the brand
  /// lime: the accent sits on top of the OSM basemap's vegetation greens
  /// (#ADD19E/#CDEBB0), which made the day-detail trail invisible over parks
  /// (Rio de Janeiro regression). Deep violet holds on every basemap surface
  /// — greens, land #F2EFE9, water #AAD3DF, white roads — and is rendered
  /// over a white casing for busy urban tiles.
  static const Color historyTrail = Color(0xFF7C3AED);

  static const Color icePaper = Color(0xFFF4F4F5);
  static const Color iceSurface = Color(0xFFFFFFFF);
  static const Color iceInk = Color(0xFF0A0A0A);
  static const Color iceMuted = Color(0xFF525252);
  static const Color iceBorder = Color(0xFFE4E4E7);
  static const Color iceDot = Color(0x1F0F172A);

  static const Color nightPaper = Color(0xFF0A0A0A);
  static const Color nightSurface = Color(0xFF171717);
  static const Color nightInk = Color(0xFFFAFAFA);
  static const Color nightMuted = Color(0xFFA3A3A3);
  static const Color nightBorder = Color(0xFF2E2E2E);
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
    brand: brand,
    colors: DsColors.light.withAccent(accent: brand.accent, ink: brand.accentInk, onAccent: brand.onAccent),
    seed: accent ?? AppColors.accent,
  );
}

ThemeData buildDarkTheme({Color? accent}) {
  final BrandTheme brand = nightBrandFor(accent);
  return _buildTheme(
    brand: brand,
    colors: DsColors.dark.withAccent(accent: brand.accent, ink: brand.accentInk, onAccent: brand.onAccent),
    seed: accent ?? AppColors.accent,
  );
}

/// Every Material text role in Inter without letter spacing, so a plain [Text] or a
/// stock Material widget reads like the mockups.
TextTheme _textTheme(DsColors c) {
  TextStyle t(double size, FontWeight w, double line, [Color? color]) => TextStyle(
        fontFamily: AppType.family,
        fontSize: size,
        fontWeight: w,
        height: line / size,
        letterSpacing: 0,
        leadingDistribution: TextLeadingDistribution.even,
        color: color ?? c.text,
      );
  return TextTheme(
    displayLarge: t(52, FontWeight.w700, 60),
    displayMedium: t(36, FontWeight.w700, 44),
    displaySmall: t(28, FontWeight.w700, 34),
    headlineLarge: t(28, FontWeight.w700, 34),
    headlineMedium: t(24, FontWeight.w700, 30),
    headlineSmall: t(20, FontWeight.w700, 26),
    titleLarge: t(20, FontWeight.w700, 26),
    titleMedium: t(16, FontWeight.w600, 20),
    titleSmall: t(14, FontWeight.w600, 20),
    bodyLarge: t(15, FontWeight.w400, 20),
    bodyMedium: t(14, FontWeight.w400, 20),
    bodySmall: t(12, FontWeight.w400, 16, c.muted),
    labelLarge: t(15, FontWeight.w600, 20),
    labelMedium: t(12, FontWeight.w600, 16),
    labelSmall: t(11, FontWeight.w500, 14),
  );
}

ThemeData _buildTheme({
  required BrandTheme brand,
  required DsColors colors,
  required Color seed,
}) {
  final DsColors c = colors;
  final SystemUiOverlayStyle overlay = systemOverlayFor(c.brightness);
  final TextTheme text = _textTheme(c);
  final ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: c.brightness,
    primary: c.accent,
    onPrimary: c.onAccent,
    primaryContainer: c.selected,
    onPrimaryContainer: c.text,
    secondary: c.isDark ? c.infoAccent : AppColors.sky,
    secondaryContainer: c.selected,
    onSecondaryContainer: c.text,
    error: c.isDark ? c.dangerAccent : c.danger,
    onError: c.isDark ? c.onAccent : Colors.white,
    errorContainer: c.dangerSoft,
    onErrorContainer: c.dangerText,
    surface: c.card,
    onSurface: c.text,
    onSurfaceVariant: c.muted,
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: c.page,
    surfaceContainerLow: c.card,
    surfaceContainer: c.card,
    surfaceContainerHigh: c.raised,
    surfaceContainerHighest: c.selected,
    outline: c.faint,
    outlineVariant: c.borderStrong,
    inverseSurface: c.isDark ? c.raised : c.text,
    onInverseSurface: const Color(0xFFFAFAFA),
    scrim: Colors.black,
  );

  OutlineInputBorder field(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: color, width: width),
      );
  final RoundedRectangleBorder buttonShape =
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button));
  final BorderSide outline = BorderSide(color: c.borderStrong);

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
    brightness: c.brightness,
    fontFamily: AppType.family,
    textTheme: text,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.page,
    canvasColor: c.card,
    dividerColor: c.divider,
    extensions: <ThemeExtension<dynamic>>[brand, c],
    // Screens that still use a stock AppBar (and package pages such as the licence
    // list) get the mockup header: square back button, 24 / 700 title, page colour.
    appBarTheme: AppBarTheme(
      backgroundColor: c.page,
      foregroundColor: c.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 60,
      titleSpacing: AppSpace.md,
      titleTextStyle: AppType.pageTitle.copyWith(color: c.text),
      systemOverlayStyle: overlay,
    ),
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (BuildContext context) => Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: c.border),
        ),
        child: const Icon(OrbIcons.back, size: 20),
      ),
      closeButtonIconBuilder: (BuildContext context) => const Icon(OrbIcons.closeW20, size: 20),
    ),
    iconTheme: IconThemeData(color: c.text, size: 20),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.card,
      isDense: true,
      // 52 dp tall at normal text size (20 dp line), growing with the text.
      // Material adds 4 dp of its own at each side: 11 + 4 = the mockups' 14 plus border.
      contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: AppSpace.lg),
      hintStyle: text.bodyLarge!.copyWith(color: c.faint),
      labelStyle: text.bodyLarge!.copyWith(color: c.muted),
      helperStyle: AppType.helper.copyWith(color: c.muted),
      helperMaxLines: 4,
      errorStyle: AppType.helper.copyWith(color: c.dangerLink),
      errorMaxLines: 4,
      prefixIconColor: c.muted,
      suffixIconColor: c.muted,
      border: field(c.borderStrong),
      enabledBorder: field(c.borderStrong),
      disabledBorder: field(c.border),
      focusedBorder: field(c.accentInk),
      errorBorder: field(c.dangerAccent),
      focusedErrorBorder: field(c.dangerAccent, 1.5),
      floatingLabelStyle: AppType.label.copyWith(color: c.accentInk),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.accentInk,
      selectionColor: c.accent.withValues(alpha: 0.3),
      selectionHandleColor: c.accent,
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(kMinTarget, kMinTarget),
        foregroundColor: c.accentInk,
        textStyle: text.titleSmall,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        disabledBackgroundColor: c.selected,
        disabledForegroundColor: c.faint,
        minimumSize: const Size(64, kMinTarget),
        textStyle: text.labelLarge!.copyWith(fontWeight: FontWeight.w700),
        shape: buttonShape,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: c.card,
        foregroundColor: c.text,
        elevation: 0,
        minimumSize: const Size(64, kMinTarget),
        textStyle: text.labelLarge,
        shape: buttonShape.copyWith(side: outline),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.text,
        minimumSize: const Size(64, kMinTarget),
        textStyle: text.labelLarge,
        shape: buttonShape,
        side: outline,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        textStyle: const WidgetStatePropertyAll<TextStyle>(AppType.label),
        side: WidgetStatePropertyAll<BorderSide>(BorderSide(color: c.border)),
        shape: WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md))),
        backgroundColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) =>
            s.contains(WidgetState.selected) ? c.selected : c.inset),
        foregroundColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) =>
            s.contains(WidgetState.selected) ? c.text : c.muted),
      ),
    ),
    cardTheme: CardThemeData(
      color: c.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: c.border),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      barrierColor: DsColors.scrim,
      insetPadding: const EdgeInsets.all(AppSpace.xxl),
      titleTextStyle: AppType.title.copyWith(color: c.text),
      contentTextStyle: AppType.text.copyWith(color: c.textSecondary),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: BorderSide(color: c.border),
      ),
    ),
    datePickerTheme: _datePicker(c, buttonShape),
    timePickerTheme: _timePicker(c, buttonShape),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.card,
      modalBackgroundColor: c.card,
      modalBarrierColor: DsColors.scrim,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      dragHandleColor: c.handle,
      dragHandleSize: const Size(36, 4),
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.sheet),
      clipBehavior: Clip.antiAlias,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.raised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      textStyle: text.bodyLarge,
      labelTextStyle: WidgetStatePropertyAll<TextStyle?>(text.bodyLarge),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button), side: outline),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.isDark ? c.raised : c.text,
      contentTextStyle: AppType.text.copyWith(color: const Color(0xFFFAFAFA)),
      actionTextColor: c.isDark ? c.accentInk : const Color(0xFFBEF264),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button), side: outline),
    ),
    tooltipTheme: TooltipThemeData(
      textStyle: AppType.helper.copyWith(color: const Color(0xFFFAFAFA)),
      decoration: BoxDecoration(
        color: const Color(0xFF2A2A2D),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
    ),
    dividerTheme: DividerThemeData(color: c.divider, thickness: 1, space: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.accentInk,
      linearTrackColor: c.selected,
      linearMinHeight: 6,
      borderRadius: BorderRadius.circular(AppRadius.pill),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.nav,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      height: 72,
      iconTheme: WidgetStateProperty.resolveWith((Set<WidgetState> s) =>
          IconThemeData(size: 22, color: s.contains(WidgetState.selected) ? c.accentInk : c.muted)),
      labelTextStyle: WidgetStateProperty.resolveWith((Set<WidgetState> s) => AppType.caption.copyWith(
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w400,
            color: s.contains(WidgetState.selected) ? c.accentInk : c.muted,
          )),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: c.nav,
      indicatorColor: Colors.transparent,
      selectedIconTheme: IconThemeData(size: 22, color: c.accentInk),
      unselectedIconTheme: IconThemeData(size: 22, color: c.muted),
      selectedLabelTextStyle: AppType.caption.copyWith(fontWeight: FontWeight.w600, color: c.accentInk),
      unselectedLabelTextStyle: AppType.caption.copyWith(color: c.muted),
    ),
    // Material 3 draws a level-3 black shadow under every FAB; on the near-black page
    // it reads as a ring around the lime button, so the FAB stays flat.
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.accent,
      foregroundColor: c.onAccent,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      disabledElevation: 0,
      extendedTextStyle: text.labelLarge!.copyWith(fontWeight: FontWeight.w700),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.muted,
      textColor: c.text,
      titleTextStyle: AppType.body.copyWith(color: c.text),
      subtitleTextStyle: AppType.helper.copyWith(color: c.muted),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) =>
          s.contains(WidgetState.selected) ? c.onAccent : c.muted),
      trackColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) =>
          s.contains(WidgetState.selected) ? c.accent : c.selected),
      trackOutlineColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) =>
          s.contains(WidgetState.selected) ? c.accent : Colors.transparent),
      checkColor: WidgetStatePropertyAll<Color>(c.onAccent),
      side: BorderSide(color: c.faint, width: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) =>
          s.contains(WidgetState.selected) ? c.accentInk : c.faint),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.card,
      selectedColor: c.accentSoft,
      side: outline,
      labelStyle: AppType.label.copyWith(color: c.text),
      showCheckmark: false,
      shape: const StadiumBorder(),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: c.accent,
      inactiveTrackColor: c.selected,
      thumbColor: c.isDark ? const Color(0xFFFAFAFA) : c.text,
      overlayColor: c.accent.withValues(alpha: 0.14),
      activeTickMarkColor: Colors.transparent,
      inactiveTickMarkColor: Colors.transparent,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11, elevation: 0, pressedElevation: 0),
      trackShape: const DsSliderTrackShape(),
      valueIndicatorColor: c.raised,
      valueIndicatorTextStyle: AppType.label.copyWith(color: c.text),
    ),
  );
}

/// The system date picker in the look of the app's dialogs.
DatePickerThemeData _datePicker(DsColors c, OutlinedBorder button) {
  WidgetStateProperty<Color?> fill() => WidgetStateProperty.resolveWith(
      (Set<WidgetState> s) => s.contains(WidgetState.selected) ? c.accent : Colors.transparent);
  WidgetStateProperty<Color?> ink(Color normal) => WidgetStateProperty.resolveWith((Set<WidgetState> s) =>
      s.contains(WidgetState.selected) ? c.onAccent : (s.contains(WidgetState.disabled) ? c.faint : normal));
  return DatePickerThemeData(
    backgroundColor: c.card,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.card),
      side: BorderSide(color: c.border),
    ),
    dividerColor: c.divider,
    headerBackgroundColor: c.card,
    headerForegroundColor: c.text,
    headerHeadlineStyle: AppType.pageTitle,
    headerHelpStyle: AppType.label,
    weekdayStyle: AppType.helper.copyWith(fontWeight: FontWeight.w600, color: c.muted),
    dayStyle: AppType.text,
    dayBackgroundColor: fill(),
    dayForegroundColor: ink(c.text),
    todayBackgroundColor: fill(),
    todayForegroundColor: ink(c.accentInk),
    todayBorder: BorderSide(color: c.accentInk),
    yearStyle: AppType.text,
    yearBackgroundColor: fill(),
    yearForegroundColor: ink(c.text),
    cancelButtonStyle: TextButton.styleFrom(foregroundColor: c.textSecondary, shape: button),
    confirmButtonStyle: TextButton.styleFrom(foregroundColor: c.accentInk, shape: button),
  );
}

/// The system time picker in the look of the app's dialogs.
TimePickerThemeData _timePicker(DsColors c, OutlinedBorder button) {
  Color pick(Set<WidgetState> s, Color on, Color off) => s.contains(WidgetState.selected) ? on : off;
  return TimePickerThemeData(
    backgroundColor: c.card,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.card),
      side: BorderSide(color: c.border),
    ),
    helpTextStyle: AppType.label.copyWith(color: c.muted),
    hourMinuteShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button)),
    hourMinuteColor: WidgetStateColor.resolveWith((Set<WidgetState> s) => pick(s, c.accentSoft, c.raised)),
    hourMinuteTextColor: WidgetStateColor.resolveWith((Set<WidgetState> s) => pick(s, c.accentSoftText, c.text)),
    dayPeriodShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
    dayPeriodBorderSide: BorderSide(color: c.borderStrong),
    dayPeriodColor: WidgetStateColor.resolveWith((Set<WidgetState> s) => pick(s, c.accentSoft, Colors.transparent)),
    dayPeriodTextColor: WidgetStateColor.resolveWith((Set<WidgetState> s) => pick(s, c.accentSoftText, c.muted)),
    dialBackgroundColor: c.raised,
    dialHandColor: c.accent,
    dialTextColor: WidgetStateColor.resolveWith((Set<WidgetState> s) => pick(s, c.onAccent, c.text)),
    entryModeIconColor: c.muted,
    cancelButtonStyle: TextButton.styleFrom(foregroundColor: c.textSecondary, shape: button),
    confirmButtonStyle: TextButton.styleFrom(foregroundColor: c.accentInk, shape: button),
  );
}

/// 4 dp rounded track that runs the full width of the slider (the Material one insets
/// both ends by the overlay radius) and has the same height on both sides of the thumb.
class DsSliderTrackShape extends RoundedRectSliderTrackShape {
  const DsSliderTrackShape();

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final double h = sliderTheme.trackHeight ?? 4;
    return Rect.fromLTWH(offset.dx, offset.dy + (parentBox.size.height - h) / 2, parentBox.size.width, h);
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 0,
  }) =>
      super.paint(
        context,
        offset,
        parentBox: parentBox,
        sliderTheme: sliderTheme,
        enableAnimation: enableAnimation,
        textDirection: textDirection,
        thumbCenter: thumbCenter,
        secondaryOffset: secondaryOffset,
        isDiscrete: isDiscrete,
        isEnabled: isEnabled,
        additionalActiveTrackHeight: 0,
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
