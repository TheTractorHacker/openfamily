import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../models/member.dart';
import '../services/speed_units.dart';
import '../theme/app_theme.dart';
import 'ds/ds.dart';

// Small pieces the driving, trips, places and people pages share, on top of the design system.

/// Inter at an exact mockup size. Without [line] it has the font's own line height, like mockup
/// text that sets no `line-height`: browsers round the part above and the part below the
/// baseline to whole pixels.
TextStyle inter(double size, {FontWeight weight = FontWeight.w400, double? line, Color? color}) => AppType.text.copyWith(
      fontSize: size,
      fontWeight: weight,
      height: line ?? ((size * 0.96875).round() + (size * 0.24121).round()) / size,
      color: color,
    );

/// True when the text is so large that side-by-side pieces should stack.
bool largeText(BuildContext context, [double from = 1.3]) => MediaQuery.textScalerOf(context).scale(16) > 16 * from;

/// The 24 dp pill with a 13 dp icon in any tint ("1 risky event", "1 speeding").
class TintPill extends StatelessWidget {
  const TintPill(this.label, {super.key, required this.fill, required this.ink, this.icon});

  /// Amber: something to look at.
  factory TintPill.warning(BuildContext context, String label, {IconData? icon, Key? key}) {
    final DsColors c = DsColors.of(context);
    return TintPill(label, key: key, icon: icon, fill: const Color(0xFFFBBF24).withValues(alpha: 0.14), ink: c.warningText);
  }

  /// Green: all good.
  factory TintPill.success(BuildContext context, String label, {IconData? icon, Key? key}) =>
      TintPill(label, key: key, icon: icon, fill: const Color(0xFF22C55E).withValues(alpha: 0.14), ink: DsColors.of(context).success);

  final String label;
  final Color fill;
  final Color ink;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 24),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(AppRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...<Widget>[Icon(icon, size: 13, color: ink), const SizedBox(width: 5)],
            Flexible(child: Text(label, style: inter(12, weight: FontWeight.w600, color: ink))),
          ],
        ),
      );
}

/// A small outlined count ("Hard braking 1").
class FactChip extends StatelessWidget {
  const FactChip(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        border: Border.all(color: c.borderStrong),
        borderRadius: BorderRadius.circular(AppRadius.tile),
      ),
      child: Text(label, style: inter(12, color: c.text)),
    );
  }
}

/// The amber offline strip of a page: a sentence that may wrap and a 44 dp Retry.
class RetryStrip extends StatelessWidget {
  const RetryStrip({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: EdgeInsets.fromLTRB(14, 8, onRetry == null ? 14 : 8, 8),
        decoration: BoxDecoration(
          color: c.warningSoft,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: c.warningBorder),
        ),
        child: Row(
          children: <Widget>[
            Expanded(child: Para(message, style: inter(13, line: 1.4, color: c.warningText))),
            if (onRetry != null) ...<Widget>[
              const SizedBox(width: AppSpace.s10),
              DsPillButton(
                label: 'Retry',
                onPressed: onRetry,
                style: DsPillStyle.amber,
                height: 44,
                radius: AppRadius.tile,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Nothing here" inside a page: a bare icon, a title and a sentence, centred.
class QuietEmpty extends StatelessWidget {
  const QuietEmpty({super.key, required this.icon, required this.title, this.message, this.action});

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: Column(
          children: <Widget>[
            ExcludeSemantics(child: Icon(icon, size: 36, color: c.faint)),
            const SizedBox(height: AppSpace.sm),
            Text(title, textAlign: TextAlign.center, style: inter(16, weight: FontWeight.w700, color: c.text)),
            if (message != null) ...<Widget>[
              const SizedBox(height: AppSpace.sm),
              Para(message!, textAlign: TextAlign.center, style: inter(13, line: 1.5, color: c.muted)),
            ],
            if (action != null) ...<Widget>[const SizedBox(height: AppSpace.md), action!],
          ],
        ),
      ),
    );
  }
}

/// A card of [PlainRow]s with a hairline between them, inset like the rows' words.
class PlainRows extends StatelessWidget {
  const PlainRows({super.key, required this.children, this.inset = 14, this.nested = false, this.dividers = true});

  final List<Widget> children;
  final double inset;

  /// Only the outline, for a list inside a sheet.
  final bool nested;
  final bool dividers;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsCard(
      padding: EdgeInsets.zero,
      clip: true,
      color: nested ? c.card : null,
      child: _Inset(
        inset: inset,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (int i = 0; i < children.length; i++) ...<Widget>[
              if (dividers && i > 0) Divider(height: 1, thickness: 1, indent: inset, endIndent: inset, color: c.divider),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _Inset extends InheritedWidget {
  const _Inset({required this.inset, required super.child});
  final double inset;
  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Inset>()?.inset ?? 14;
  @override
  bool updateShouldNotify(_Inset old) => inset != old.inset;
}

/// A row with a plain icon (no tile): icon 20, title 15 / 600, second line 12.
class PlainRow extends StatelessWidget {
  const PlainRow({
    super.key,
    required this.title,
    this.icon,
    this.iconColor,
    this.leading,
    this.subtitle,
    this.titleStyle,
    this.trailing,
    this.chevron = false,
    this.onTap,
    this.minHeight = 56,
    this.gap = 12,
    this.semanticLabel,
  });

  final String title;
  final IconData? icon;

  /// The accent when null.
  final Color? iconColor;
  final Widget? leading;
  final String? subtitle;
  final TextStyle? titleStyle;
  final Widget? trailing;
  final bool chevron;
  final VoidCallback? onTap;
  final double minHeight;
  final double gap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Widget? lead = leading ?? (icon == null ? null : Icon(icon, size: 20, color: iconColor ?? c.accentInk));
    return Semantics(
      container: true,
      button: onTap != null,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      onTap: semanticLabel == null ? null : onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: _Inset.of(context), vertical: 6),
              child: Row(
                children: <Widget>[
                  if (lead != null) ...<Widget>[lead, SizedBox(width: gap)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(title, style: titleStyle ?? inter(15, weight: FontWeight.w600, color: c.text)),
                        if (subtitle != null) Text(subtitle!, style: inter(12, color: c.muted)),
                      ],
                    ),
                  ),
                  if (trailing != null) ...<Widget>[SizedBox(width: gap), trailing!],
                  if (chevron) ...<Widget>[
                    SizedBox(width: gap),
                    Icon(OrbIcons.chevronRight, size: 16, color: c.faint),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A card that is one button, with its words read as one sentence.
class TapCard extends StatelessWidget {
  const TapCard({
    super.key,
    required this.child,
    required this.onTap,
    required this.label,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    this.expanded,
  });

  final Widget child;
  final VoidCallback onTap;
  final String label;
  final EdgeInsetsGeometry padding;
  final bool? expanded;

  @override
  Widget build(BuildContext context) => Semantics(
        expanded: expanded,
        container: true,
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: DsCard(onTap: onTap, padding: padding, child: child),
      );
}

/// Figures in equal columns, value over label ("9.1 mi / Distance"). At large text or in little
/// room it uses fewer columns, and at last one figure per line.
class StatGrid extends StatelessWidget {
  const StatGrid({
    super.key,
    required this.stats,
    this.columns = 4,
    this.gap = 6,
    this.rowGap = 12,
    this.valueSize = 14,
    this.labelSize = 11,
    this.minColumnWidth = 66,
  });

  final List<DsStat> stats;
  final int columns;
  final double gap;
  final double rowGap;
  final double valueSize;
  final double labelSize;
  final double minColumnWidth;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final double min = MediaQuery.textScalerOf(context).scale(minColumnWidth);
    Widget cell(DsStat s) => Semantics(
          container: true,
          label: s.semanticLabel ?? '${s.label}: ${s.value}',
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(s.value, maxLines: 1, style: inter(valueSize, weight: FontWeight.w700, color: c.text)),
              ),
              Text(s.label, style: inter(labelSize, color: c.muted)),
            ],
          ),
        );
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints box) {
      int cols = columns;
      while (cols > 1 && (box.maxWidth - gap * (cols - 1)) / cols < min) {
        cols = cols ~/ 2;
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < stats.length; i += cols)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : rowGap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  for (int j = i; j < i + cols; j++) ...<Widget>[
                    if (j > i) SizedBox(width: gap),
                    Expanded(child: j < stats.length ? cell(stats[j]) : const SizedBox.shrink()),
                  ],
                ],
              ),
            ),
        ],
      );
    });
  }
}

/// A sentence with one tappable phrase in the accent colour, underlined.
class LinkSentence extends StatefulWidget {
  const LinkSentence({
    super.key,
    required this.before,
    required this.link,
    required this.after,
    required this.onTap,
    this.style,
  });

  final String before;
  final String link;
  final String after;
  final VoidCallback onTap;
  final TextStyle? style;

  @override
  State<LinkSentence> createState() => _LinkSentenceState();
}

class _LinkSentenceState extends State<LinkSentence> {
  late final TapGestureRecognizer _tap = TapGestureRecognizer()..onTap = () => widget.onTap();

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Text.rich(
      TextSpan(
        style: widget.style ?? inter(12, line: 1.45, color: c.muted),
        children: <InlineSpan>[
          TextSpan(text: widget.before),
          TextSpan(
            text: widget.link,
            recognizer: _tap,
            style: TextStyle(color: c.accentInk, decoration: TextDecoration.underline, decorationColor: c.accentInk),
          ),
          TextSpan(text: widget.after),
        ],
      ),
    );
  }
}

/// A quiet 12 / 1.45 note on the page.
class PageNote extends StatelessWidget {
  const PageNote(this.text, {super.key, this.size = 12, this.line = 1.45});
  final String text;
  final double size;
  final double line;
  @override
  Widget build(BuildContext context) => Para(text, style: inter(size, line: line, color: DsColors.of(context).muted));
}

/// Behind a small map until its tiles are in.
Color mapBackground(BuildContext context) =>
    DsColors.of(context).isDark ? const Color(0xFF131316) : const Color(0xFFE9E9EC);

/// The casing of a trail and of the pins on it, on light and dark tiles.
const Color kMapPaper = Color(0xFFFAFAFA);

/// The glyph of a saved place's type.
IconData placeGlyph(String type) => switch (type) {
      'home' => OrbIcons.home,
      'work' => OrbIcons.briefcase,
      'school' => OrbIcons.school,
      'gym' => OrbIcons.gym,
      _ => OrbIcons.pin,
    };

/// The glyph of what somebody is doing; null when there is nothing to show.
IconData? movementGlyph(MovementType m) => switch (m) {
      MovementType.car => OrbIcons.car,
      MovementType.bike => OrbIcons.bike,
      MovementType.boat => OrbIcons.boat,
      MovementType.plane => OrbIcons.plane,
      MovementType.home => OrbIcons.home,
      MovementType.work => OrbIcons.briefcase,
      MovementType.gym => OrbIcons.gym,
      MovementType.star => OrbIcons.star,
      MovementType.none => null,
    };

/// The primary button of a form at its mockup height, with the busy state of [DsBusyButton].
class FormButton extends StatelessWidget {
  const FormButton({super.key, required this.label, required this.onPressed, this.busy = false, this.height = 56, this.icon});

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final double height;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => busy
      ? DsBusyButton(label: label, onPressed: null, busy: true, height: height)
      : DsPillButton(label: label, onPressed: onPressed, height: height, fontSize: 15, icon: icon, iconSize: 20);
}

/// A 12 / 1.4 muted line under a field.
class FieldNote extends StatelessWidget {
  const FieldNote(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Para(text, style: inter(12, line: 1.4, color: DsColors.of(context).muted));
}

/// A distance as the driving pages write it: "9.1 mi", "14.6 mi", "61 mi", "0 mi". A [total]
/// over several drives is a whole number from 10 up.
String tripDistance(UnitSystem u, double meters, {bool total = false}) {
  final double v = u.distanceFromMeters(meters);
  if (meters > 0 && v < 0.1) return u.formatDistance(meters);
  final String text = v.toStringAsFixed(v < (total ? 10 : 100) ? 1 : 0);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text} ${u.distanceLabel}';
}

/// "2h 10m", "34 min", "45 s", "0 min".
String shortDuration(Duration d) {
  if (d.inSeconds > 0 && d.inSeconds < 60) return '${d.inSeconds} s';
  final int mins = (d.inSeconds / 60).round();
  if (mins < 60) return '$mins min';
  final int m = mins % 60;
  return m == 0 ? '${mins ~/ 60}h' : '${mins ~/ 60}h ${m}m';
}

/// A paragraph as tall as its lines really are. Flutter rounds every line up to a whole pixel,
/// so a 12 / 1.4 text (16.8 a line) grows by a pixel every few lines and pushes the page down;
/// this takes the rounding back, off the empty space under the last line. [style] needs a
/// font size and a height.
class Para extends StatelessWidget {
  const Para(String this.text, {super.key, required this.style, this.textAlign}) : span = null;
  const Para.rich(InlineSpan this.span, {super.key, required this.style, this.textAlign}) : text = null;

  final String? text;
  final InlineSpan? span;
  final TextStyle style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => _TrueLines(
        line: MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!,
        child: span == null
            ? Text(text!, style: style, textAlign: textAlign)
            : Text.rich(span!, style: style, textAlign: textAlign),
      );
}

class _TrueLines extends SingleChildRenderObjectWidget {
  const _TrueLines({required this.line, required Widget super.child});

  final double line;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTrueLines(line);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) =>
      (renderObject as _RenderTrueLines).line = line;
}

class _RenderTrueLines extends RenderProxyBox {
  _RenderTrueLines(this._line);

  double _line;
  set line(double v) {
    if (v == _line) return;
    _line = v;
    markNeedsLayout();
  }

  double _true(double h) => ((h / _line).round() * _line).roundToDouble();

  @override
  double computeMinIntrinsicHeight(double width) => _true(super.computeMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) => _true(super.computeMaxIntrinsicHeight(width));

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final Size s = child!.getDryLayout(constraints.copyWith(minHeight: 0));
    return constraints.constrain(Size(s.width, _true(s.height)));
  }

  @override
  void performLayout() {
    child!.layout(constraints.copyWith(minHeight: 0), parentUsesSize: true);
    size = constraints.constrain(Size(child!.size.width, _true(child!.size.height)));
  }
}
