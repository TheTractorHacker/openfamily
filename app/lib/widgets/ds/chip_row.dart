import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'surface.dart';

/// Chips laid out the one way: start-aligned on the page gutter, 8 dp apart both ways,
/// wrapping onto a second line at large text. The caller supplies the gutter.
///
/// Leave a chip out when the same fact is already shown nearby.
class DsChipRow extends StatelessWidget {
  const DsChipRow(
      {super.key, required this.children, this.alignment = WrapAlignment.start, this.spacing = AppSpace.sm});

  final List<Widget> children;
  final WrapAlignment alignment;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: alignment,
      spacing: spacing,
      runSpacing: spacing,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
  }
}

/// A selectable chip: 44 dp pill, 13 / 600, outline; the chosen one gets the accent outline
/// and wash. [squared] is the radius 12 version used in equal-width rows (minutes, days).
class DsChoiceChip extends StatelessWidget {
  const DsChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.leading,
    this.squared = false,
    this.height = 44,
    this.padding = AppSpace.s14,
    this.semanticLabel,
    this.multiple = false,
  });

  final String label;
  final bool selected;

  /// Null disables it.
  final VoidCallback? onTap;
  final IconData? icon;

  /// Replaces [icon], e.g. an avatar.
  final Widget? leading;
  final bool squared;
  final double height;
  final double padding;
  final String? semanticLabel;

  /// Several chips of the row can be on at once (days of the week).
  final bool multiple;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius r = BorderRadius.circular(squared ? AppRadius.md : AppRadius.pill);
    final Color ink = onTap == null ? c.faint : c.text;
    return DsTapTarget(
        child: Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      selected: selected,
      inMutuallyExclusiveGroup: multiple ? null : true,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? (squared ? c.selected : c.accentSoft) : DsSurface.controlFill(context),
        shape: RoundedRectangleBorder(
          borderRadius: r,
          side: BorderSide(color: selected ? c.accentInk : c.borderStrong),
        ),
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height, minWidth: height),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: padding, vertical: AppSpace.xs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  if (leading != null || icon != null) ...<Widget>[
                    leading ?? Icon(icon, size: 16, color: ink),
                    const SizedBox(width: AppSpace.sm),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: AppType.label.copyWith(color: ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
  }
}
