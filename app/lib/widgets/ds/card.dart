import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'surface.dart';

/// How a card is coloured.
enum DsCardTone { normal, nested, accent, warning, danger, info }

/// The mockup card: #171717, 1 px outline, radius 16 (20 for hero cards, 24 for the big
/// invite card). [tone] accent / warning / danger draw only the OUTLINE in that colour
/// (a check that needs attention); for a tinted fill use a notice.
class DsCard extends StatelessWidget {
  const DsCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpace.lg),
    this.radius = AppRadius.lg,
    this.tone = DsCardTone.normal,
    this.onTap,
    this.semanticLabel,
    this.clip = false,
    this.borderWidth = 1,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final DsCardTone tone;

  /// Makes the whole card one button.
  final VoidCallback? onTap;
  final String? semanticLabel;

  /// Clip the child to the rounded corners (a map or photo at the top of the card).
  final bool clip;
  final double borderWidth;

  /// Overrides the fill.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Color fill = color ?? (tone == DsCardTone.nested ? c.nested : c.card);
    final Color line = switch (tone) {
      DsCardTone.normal || DsCardTone.nested => c.border,
      DsCardTone.accent => c.accentInk,
      DsCardTone.warning => c.warningBorder,
      DsCardTone.danger => c.dangerBorder,
      DsCardTone.info => c.infoBorder,
    };
    final BorderRadius r = BorderRadius.circular(radius);
    Widget body = Padding(
      padding: padding.add(EdgeInsets.all(borderWidth)),
      child: DsSurface(child: child),
    );
    if (onTap != null) body = InkWell(onTap: onTap, borderRadius: r, child: body);
    final Widget card = Material(
      color: fill,
      shape: RoundedRectangleBorder(borderRadius: r, side: BorderSide(color: line, width: borderWidth)),
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      child: body,
    );
    if (onTap == null && semanticLabel == null) return card;
    return Semantics(
      container: true,
      button: onTap != null,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      onTap: semanticLabel == null ? null : onTap,
      child: card,
    );
  }
}

/// A dark well for a key, a command or a code block.
class DsWell extends StatelessWidget {
  const DsWell({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpace.s14),
    this.radius = AppRadius.md,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.inset,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.border),
      ),
      child: Padding(padding: padding, child: DsSurface(child: child)),
    );
  }
}
