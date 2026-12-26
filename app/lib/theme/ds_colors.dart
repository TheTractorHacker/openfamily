import 'package:flutter/material.dart';

/// The mockups' colour roles, for dark (exact values) and light (same roles, derived).
///
/// `final DsColors c = DsColors.of(context);` then `c.card`, `c.muted`, `c.warningText`...
/// Everything lime comes from the person's accent choice, so never write a hex lime.
@immutable
class DsColors extends ThemeExtension<DsColors> {
  const DsColors({
    required this.brightness,
    required this.page,
    required this.card,
    required this.raised,
    required this.nested,
    required this.inset,
    required this.selected,
    required this.nav,
    required this.border,
    required this.borderStrong,
    required this.divider,
    required this.handle,
    required this.text,
    required this.textSecondary,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accentInk,
    required this.onAccent,
    required this.accentSoft,
    required this.accentSoftText,
    required this.danger,
    required this.dangerSoft,
    required this.dangerTile,
    required this.dangerBorder,
    required this.dangerText,
    required this.dangerLink,
    required this.dangerAccent,
    required this.warningSoft,
    required this.warningBorder,
    required this.warningText,
    required this.warningAccent,
    required this.infoSoft,
    required this.infoBorder,
    required this.infoText,
    required this.infoAccent,
    required this.success,
    required this.trail,
  });

  final Brightness brightness;

  /// Page background (#0a0a0a).
  final Color page;

  /// Cards, sheets, dialogs, fields and secondary buttons on the page (#171717).
  final Color card;

  /// Controls and icon tiles that sit on a card (#222224).
  final Color raised;

  /// A card inside a sheet (#1d1d1f).
  final Color nested;

  /// Wells: code boxes and segmented tracks on a card (#0a0a0a).
  final Color inset;

  /// Selected segment, off toggles, empty progress, neutral chips (#2a2a2d).
  final Color selected;

  /// Bottom tab bar, and the People / Places track on the map sheet (#0f0f10).
  final Color nav;

  /// Card outline (.1), button and field outline (.12), row divider (.08).
  final Color border;
  final Color borderStrong;
  final Color divider;

  /// Grab handle of a sheet (.2).
  final Color handle;

  /// #fafafa / #d4d4d4 / #a3a3a3 / #737373 (chevrons, placeholders, disabled).
  final Color text;
  final Color textSecondary;
  final Color muted;
  final Color faint;

  /// The person's accent: fills. [accentInk] is the accent for glyphs, links and labels
  /// (the same colour in dark, darkened until it reads in light).
  final Color accent;
  final Color accentInk;
  final Color onAccent;

  /// Accent wash (.14) for selected chips and accent tiles, and the label on it (#bef264).
  final Color accentSoft;
  final Color accentSoftText;

  /// Solid danger (#dc2626, white text).
  final Color danger;

  /// Soft danger: fill, icon tile on it, outline, text. [dangerLink] is the text of a
  /// destructive row or text button (#fca5a5), [dangerAccent] its icons (#f87171).
  final Color dangerSoft;
  final Color dangerTile;
  final Color dangerBorder;
  final Color dangerText;
  final Color dangerLink;
  final Color dangerAccent;

  final Color warningSoft;
  final Color warningBorder;
  final Color warningText;
  final Color warningAccent;

  final Color infoSoft;
  final Color infoBorder;
  final Color infoText;
  final Color infoAccent;

  /// Green "it is on" text (#86efac).
  final Color success;

  /// Route line on a map (#a78bfa on dark tiles).
  final Color trail;

  bool get isDark => brightness == Brightness.dark;

  /// Dim behind sheets and dialogs.
  static const Color scrim = Color(0x99000000);

  /// Amber button on a warning ("Fix", "Retry"), black text on it. Both themes.
  static const Color warningButton = Color(0xFFFBBF24);
  static const Color onWarningButton = Color(0xFF0A0A0A);

  static const DsColors dark = DsColors(
    brightness: Brightness.dark,
    page: Color(0xFF0A0A0A),
    card: Color(0xFF171717),
    raised: Color(0xFF222224),
    nested: Color(0xFF1D1D1F),
    inset: Color(0xFF0A0A0A),
    selected: Color(0xFF2A2A2D),
    nav: Color(0xFF0F0F10),
    border: Color(0x1AFAFAFA),
    borderStrong: Color(0x1FFAFAFA),
    divider: Color(0x14FAFAFA),
    handle: Color(0x33FAFAFA),
    text: Color(0xFFFAFAFA),
    textSecondary: Color(0xFFD4D4D4),
    muted: Color(0xFFA3A3A3),
    faint: Color(0xFF737373),
    accent: Color(0xFFA3E635),
    accentInk: Color(0xFFA3E635),
    onAccent: Color(0xFF0A0A0A),
    accentSoft: Color(0x24A3E635),
    accentSoftText: Color(0xFFBEF264),
    danger: Color(0xFFDC2626),
    dangerSoft: Color(0xFF2A1111),
    dangerTile: Color(0xFF3A1616),
    dangerBorder: Color(0x66F87171),
    dangerText: Color(0xFFFECACA),
    dangerLink: Color(0xFFFCA5A5),
    dangerAccent: Color(0xFFF87171),
    warningSoft: Color(0xFF251D0C),
    warningBorder: Color(0x4DFBBF24),
    warningText: Color(0xFFFDE68A),
    warningAccent: Color(0xFFFBBF24),
    infoSoft: Color(0xFF0C1A2A),
    infoBorder: Color(0x4D7DD3FC),
    infoText: Color(0xFFBAE6FD),
    infoAccent: Color(0xFF7DD3FC),
    success: Color(0xFF86EFAC),
    trail: Color(0xFFA78BFA),
  );

  static const DsColors light = DsColors(
    brightness: Brightness.light,
    page: Color(0xFFF4F4F5),
    card: Color(0xFFFFFFFF),
    raised: Color(0xFFF4F4F5),
    nested: Color(0xFFFAFAFA),
    inset: Color(0xFFF4F4F5),
    selected: Color(0xFFE4E4E7),
    nav: Color(0xFFFFFFFF),
    border: Color(0x1A0A0A0A),
    borderStrong: Color(0x290A0A0A),
    divider: Color(0x140A0A0A),
    handle: Color(0x330A0A0A),
    text: Color(0xFF0A0A0A),
    textSecondary: Color(0xFF404040),
    muted: Color(0xFF525252),
    faint: Color(0xFF737373),
    accent: Color(0xFF8FD400),
    accentInk: Color(0xFF3F6212),
    onAccent: Color(0xFF0A0A0A),
    accentSoft: Color(0x338FD400),
    accentSoftText: Color(0xFF365314),
    danger: Color(0xFFDC2626),
    dangerSoft: Color(0xFFFEF2F2),
    dangerTile: Color(0xFFFEE2E2),
    dangerBorder: Color(0x59DC2626),
    dangerText: Color(0xFF991B1B),
    dangerLink: Color(0xFFB91C1C),
    dangerAccent: Color(0xFFDC2626),
    warningSoft: Color(0xFFFFFBEB),
    warningBorder: Color(0x73D97706),
    warningText: Color(0xFF78350F),
    warningAccent: Color(0xFFB45309),
    infoSoft: Color(0xFFF0F9FF),
    infoBorder: Color(0x590284C7),
    infoText: Color(0xFF0C4A6E),
    infoAccent: Color(0xFF0369A1),
    success: Color(0xFF166534),
    trail: Color(0xFF7C3AED),
  );

  /// The mockup colours with the person's accent in place of lime.
  DsColors withAccent({required Color accent, required Color ink, required Color onAccent}) {
    if (accent == this.accent) return this;
    return copyWith(
      accent: accent,
      accentInk: ink,
      onAccent: onAccent,
      accentSoft: accent.withValues(alpha: isDark ? 0.14 : 0.2),
      accentSoftText: isDark ? Color.lerp(ink, Colors.white, 0.3)! : Color.lerp(ink, Colors.black, 0.2)!,
    );
  }

  static DsColors of(BuildContext context) {
    final ThemeData t = Theme.of(context);
    return t.extension<DsColors>() ?? (t.brightness == Brightness.dark ? dark : light);
  }

  /// Colours for people without a photo: dark letters read on every one of them.
  static const List<Color> _people = <Color>[
    Color(0xFF7DD3FC),
    Color(0xFFF9A8D4),
    Color(0xFFFDBA74),
    Color(0xFFC4B5FD),
    Color(0xFFFCD34D),
    Color(0xFF5EEAD4),
    Color(0xFFFCA5A5),
    Color(0xFFA5B4FC),
  ];

  /// A stable colour for the person with this id (you get the accent instead).
  static Color person(String id) {
    int h = 0;
    for (final int u in id.codeUnits) {
      h = (h * 31 + u) & 0x3FFFFFFF;
    }
    return _people[h % _people.length];
  }

  @override
  DsColors copyWith({
    Color? accent,
    Color? accentInk,
    Color? onAccent,
    Color? accentSoft,
    Color? accentSoftText,
  }) =>
      _build(
        (Color Function(DsColors) f) => f(this),
        accent: accent ?? this.accent,
        accentInk: accentInk ?? this.accentInk,
        onAccent: onAccent ?? this.onAccent,
        accentSoft: accentSoft ?? this.accentSoft,
        accentSoftText: accentSoftText ?? this.accentSoftText,
      );

  @override
  DsColors lerp(ThemeExtension<DsColors>? other, double t) {
    if (other is! DsColors) return this;
    Color mix(Color Function(DsColors) f) => Color.lerp(f(this), f(other), t)!;
    return (t < 0.5 ? this : other)._build(
      mix,
      accent: mix((DsColors c) => c.accent),
      accentInk: mix((DsColors c) => c.accentInk),
      onAccent: mix((DsColors c) => c.onAccent),
      accentSoft: mix((DsColors c) => c.accentSoft),
      accentSoftText: mix((DsColors c) => c.accentSoftText),
    );
  }

  DsColors _build(
    Color Function(Color Function(DsColors)) pick, {
    required Color accent,
    required Color accentInk,
    required Color onAccent,
    required Color accentSoft,
    required Color accentSoftText,
  }) =>
      DsColors(
        brightness: brightness,
        page: pick((DsColors c) => c.page),
        card: pick((DsColors c) => c.card),
        raised: pick((DsColors c) => c.raised),
        nested: pick((DsColors c) => c.nested),
        inset: pick((DsColors c) => c.inset),
        selected: pick((DsColors c) => c.selected),
        nav: pick((DsColors c) => c.nav),
        border: pick((DsColors c) => c.border),
        borderStrong: pick((DsColors c) => c.borderStrong),
        divider: pick((DsColors c) => c.divider),
        handle: pick((DsColors c) => c.handle),
        text: pick((DsColors c) => c.text),
        textSecondary: pick((DsColors c) => c.textSecondary),
        muted: pick((DsColors c) => c.muted),
        faint: pick((DsColors c) => c.faint),
        accent: accent,
        accentInk: accentInk,
        onAccent: onAccent,
        accentSoft: accentSoft,
        accentSoftText: accentSoftText,
        danger: pick((DsColors c) => c.danger),
        dangerSoft: pick((DsColors c) => c.dangerSoft),
        dangerTile: pick((DsColors c) => c.dangerTile),
        dangerBorder: pick((DsColors c) => c.dangerBorder),
        dangerText: pick((DsColors c) => c.dangerText),
        dangerLink: pick((DsColors c) => c.dangerLink),
        dangerAccent: pick((DsColors c) => c.dangerAccent),
        warningSoft: pick((DsColors c) => c.warningSoft),
        warningBorder: pick((DsColors c) => c.warningBorder),
        warningText: pick((DsColors c) => c.warningText),
        warningAccent: pick((DsColors c) => c.warningAccent),
        infoSoft: pick((DsColors c) => c.infoSoft),
        infoBorder: pick((DsColors c) => c.infoBorder),
        infoText: pick((DsColors c) => c.infoText),
        infoAccent: pick((DsColors c) => c.infoAccent),
        success: pick((DsColors c) => c.success),
        trail: pick((DsColors c) => c.trail),
      );
}
