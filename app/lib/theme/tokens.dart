import 'package:flutter/material.dart';

/// Spacing scale (dp): 4 / 8 / 10 / 12 / 14 / 16 / 24 as in the mockups.
abstract final class AppSpace {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;

  /// Gap between stacked buttons and between tiles of a grid.
  static const double s10 = 10;

  /// Default gap between the blocks of a page.
  static const double md = 12;
  static const double s14 = 14;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;

  /// Horizontal page gutter.
  static const double gutter = 16;

  /// Where the first line of a page starts, measured from the top of the screen,
  /// and the free space under its last button (mockup page padding 52 / 28).
  static const double pageTop = 52;
  static const double pageBottom = 28;
}

/// Corner radius scale.
abstract final class AppRadius {
  static const double sm = 8;

  /// Segment inside a segmented control.
  static const double segment = 9;

  /// 36 dp icon tiles and 36 dp buttons.
  static const double tile = 10;

  /// Square icon buttons, text fields, 44 dp buttons, segmented controls.
  static const double md = 12;

  /// 48 to 56 dp buttons and radio cards.
  static const double button = 14;

  /// Cards, list groups, notices.
  static const double lg = 16;

  /// Hero cards and dialogs.
  static const double card = 20;

  /// Bottom sheets and big hero cards.
  static const double xl = 24;
  static const double pill = 999;

  /// Top corners of bottom sheets.
  static const BorderRadius sheet = BorderRadius.vertical(
    top: Radius.circular(xl),
  );
}

/// Minimum interactive size (Material / WCAG 2.2 target). Controls the mockups draw
/// smaller (44 dp squares, 28 dp toggles) keep that look and extend their hit and
/// semantics area to this size with `DsTapTarget`.
const double kMinTarget = 48;

/// Type scale of the mockups, all in the bundled Inter font. Sizes scale with the
/// user's text setting, so layouts built from these must never assume a fixed height.
///
/// `leadingDistribution.even` splits the line height like CSS does, so a style with
/// the mockup's size and line height puts its text on the same pixels.
abstract final class AppType {
  static const String family = 'Inter';

  /// Inter's own line height. Mockup text without a `line-height` uses it: copy a style
  /// with `height: AppType.normalLine` when a block must be exact to the pixel.
  static const double normalLine = 1.2102;

  /// Title of a root tab: 28 / 700.
  static const TextStyle rootTitle = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 28,
    fontWeight: FontWeight.w700,
    height: 1.2142857,
  );

  /// Title of a pushed page (next to the back button): 24 / 700.
  static const TextStyle pageTitle = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 24,
    fontWeight: FontWeight.w700,
    height: 1.2,
  );

  /// Heading inside a page, sheet or dialog: 20 / 700.
  static const TextStyle title = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 20,
    fontWeight: FontWeight.w700,
    height: 1.3,
  );

  /// Smaller heading (card title, panel title): 18 / 700.
  static const TextStyle heading = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 18,
    fontWeight: FontWeight.w700,
    height: 1.3,
  );

  /// Strong line, stat value: 16 / 700.
  static const TextStyle headline = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 16,
    fontWeight: FontWeight.w700,
    height: 1.25,
  );

  /// Row title: 15 / 600.
  static const TextStyle body = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 15,
    fontWeight: FontWeight.w600,
    height: 20 / 15,
  );

  /// Running text: 14 / 400, line height 1.5, usually in `DsColors.textSecondary`.
  static const TextStyle text = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.5,
  );

  /// Smaller running text and row details: 13 / 400, usually muted.
  static const TextStyle secondary = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.4,
  );

  /// Second line of a row, help under a field: 12 / 400, line 16.
  static const TextStyle helper = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 16 / 12,
  );

  /// The smallest text (chart axes, tab labels): 11.
  static const TextStyle caption = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 11,
    fontWeight: FontWeight.w400,
    height: 14 / 11,
  );

  /// Section label and field label: 13 / 600, sentence case.
  static const TextStyle label = TextStyle(
    fontFamily: family,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 13,
    fontWeight: FontWeight.w600,
    height: 16 / 13,
  );

  /// Keys, codes and fingerprints. Android's `monospace`, Menlo on iOS.
  static const TextStyle mono = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: <String>['Menlo', 'Courier New'],
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
  );
}

/// Motion tokens. Always route durations through [AppMotion.of] so the
/// OS "remove animations" setting is honoured.
abstract final class AppMotion {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 250);

  /// [d] unless the platform asks to disable animations.
  static Duration of(BuildContext context, [Duration d = normal]) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false ? Duration.zero : d;
}

/// Elevation shadow for floating map controls.
const List<BoxShadow> kFloatShadow = <BoxShadow>[
  BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 2)),
];
