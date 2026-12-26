import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'surface.dart';

/// The mockup button kinds.
enum DsPillStyle {
  /// Lime, the ONE primary action of a screen.
  filled,

  /// Secondary: card fill with an outline (raised fill inside a card or sheet).
  tonal,

  /// Same look as [tonal].
  outlined,

  /// Solid red: SOS, delete for good.
  danger,

  /// Dark red with an outline: call emergency services, log out everywhere.
  softDanger,

  /// Clear with an outline and light red words: log out on this phone, leave, remove.
  dangerOutline,

  /// Dark amber with an outline.
  warning,

  /// Solid amber, for the short button on a warning strip (Fix, Retry).
  amber,

  /// Words only: "Not now", "Skip".
  text,
}

/// The mockup button. Radius 14, at least 48 dp tall (stretched: 54 for
/// filled and danger, 52 for the rest), grows with
/// large text and wraps to two lines instead of clipping.
///
/// Set [height] to the mockup's number (36, 44, 48, 52, 54, 56, 60...); type size and
/// corner radius follow it (36: 13/radius 10, 44: 13/radius 12, 48 and up: 15/radius 14,
/// primary buttons of 54 and up: 16) and can be overridden with [fontSize] and [radius].
class DsPillButton extends StatelessWidget {
  const DsPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.style = DsPillStyle.filled,
    this.semanticLabel,
    this.floating = false,
    this.iconWidget,
    this.height,
    this.fontSize,
    this.radius,
    this.iconSize,
    this.padding,
    this.color,
    this.borderColor,
    this.weight,
    this.trailing,
  });

  /// Secondary button.
  const DsPillButton.secondary({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.semanticLabel,
    this.iconWidget,
    this.height,
    this.fontSize,
    this.radius,
    this.iconSize,
    this.padding,
    this.color,
    this.trailing,
  })  : style = DsPillStyle.tonal,
        borderColor = null,
        weight = null,
        floating = false;

  /// The 44 dp button at the end of a row or in a card ("Edit", "Copy", "Add").
  const DsPillButton.small({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.style = DsPillStyle.tonal,
    this.semanticLabel,
    this.iconWidget,
    this.height = 44,
    this.fontSize,
    this.radius,
    this.iconSize = 16,
    this.padding,
    this.color,
    this.trailing,
  })  : borderColor = null,
        weight = null,
        floating = false;

  /// Words only, 44 dp target.
  const DsPillButton.text({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.semanticLabel,
    this.iconWidget,
    this.height = 44,
    this.fontSize = 14,
    this.radius,
    this.iconSize,
    this.padding,
    this.color,
    this.trailing,
  })  : style = DsPillStyle.text,
        borderColor = null,
        weight = null,
        floating = false;

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  /// Replaces [icon] with an arbitrary leading widget (e.g. an animated one).
  final Widget? iconWidget;
  final DsPillStyle style;
  final String? semanticLabel;

  /// Adds a drop shadow, for buttons that sit over the map.
  final bool floating;

  /// Drawn height at normal text size.
  final double? height;
  final double? fontSize;
  final double? radius;
  final double? iconSize;

  /// Horizontal padding; 16 by default (14 on 44 dp buttons, 12 on 36 dp ones).
  final double? padding;

  /// Overrides the label (and icon) colour, e.g. a danger-coloured text button.
  final Color? color;

  /// Overrides the colour of the outline, on the kinds that have one.
  final Color? borderColor;

  /// Overrides the weight of the label (700 on filled and danger, 600 on the rest).
  final FontWeight? weight;

  /// After the label, e.g. a chevron.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => DsTapTarget(
          child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints c) => _build(context, c.hasTightWidth),
      ));

  Widget _build(BuildContext context, bool stretched) {
    final DsColors c = DsColors.of(context);
    final bool enabled = onPressed != null;
    final bool strong = style == DsPillStyle.filled || style == DsPillStyle.danger;
    final double h = height ?? (stretched ? (strong ? 54 : 52) : kMinTarget);
    final double r = radius ??
        (h < 40
            ? AppRadius.tile
            : h < 48
                ? AppRadius.md
                : AppRadius.button);
    final double size = fontSize ?? (h < 48 ? 13 : (strong && h >= 54 ? 16 : 15));
    final (Color bg, Color fg, Color? line) = switch (style) {
      DsPillStyle.filled => (c.accent, c.onAccent, null),
      DsPillStyle.tonal || DsPillStyle.outlined => (DsSurface.controlFill(context), c.text, c.borderStrong),
      DsPillStyle.danger => (c.danger, Colors.white, null),
      DsPillStyle.softDanger => (c.dangerSoft, c.dangerText, c.dangerBorder),
      DsPillStyle.dangerOutline => (Colors.transparent, c.dangerLink, c.border),
      DsPillStyle.warning => (c.warningSoft, c.warningText, c.warningBorder),
      DsPillStyle.amber => (DsColors.warningButton, DsColors.onWarningButton, null),
      DsPillStyle.text => (Colors.transparent, c.textSecondary, null),
    };
    // A primary button that cannot be pressed yet is a grey block, everything else dims.
    final bool grey = !enabled && style == DsPillStyle.filled;
    final Color fill = grey ? c.selected : bg;
    final Color ink = grey ? c.faint : (color ?? fg);
    final BorderRadius corners = BorderRadius.circular(r);
    final Widget content = Row(
      mainAxisSize: stretched ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (icon != null || iconWidget != null) ...<Widget>[
          iconWidget ?? Icon(icon, size: iconSize ?? (h >= 54 ? 20 : 18)),
          SizedBox(width: h < 48 ? 6 : (h >= 54 ? AppSpace.s10 : AppSpace.sm)),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: AppType.body.copyWith(
              fontSize: size,
              height: 1.25,
              fontWeight: weight ?? (strong ? FontWeight.w700 : FontWeight.w600),
              color: ink,
            ),
          ),
        ),
        if (trailing != null) ...<Widget>[const SizedBox(width: 6), trailing!],
      ],
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      onTap: onPressed,
      child: Opacity(
        opacity: enabled || grey ? 1 : 0.45,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: corners,
            boxShadow: floating ? kFloatShadow : null,
          ),
          child: Material(
            color: fill,
            shape: RoundedRectangleBorder(
              borderRadius: corners,
              side: line == null ? BorderSide.none : BorderSide(color: borderColor ?? line),
            ),
            child: InkWell(
              borderRadius: corners,
              onTap: onPressed,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: h),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: padding ??
                        (h < 40
                            ? AppSpace.md
                            : h < 48
                                ? AppSpace.s14
                                : AppSpace.lg),
                    vertical: h < 48 ? AppSpace.xs : AppSpace.sm,
                  ),
                  child: IconTheme(data: IconThemeData(color: ink, size: 18), child: content),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The same button under its plain name.
typedef DsButton = DsPillButton;

/// The square 44 dp icon button: page back, header actions, row actions, map controls.
/// Radius 12, card fill with an outline (raised fill inside a card or sheet).
class DsIconButton extends StatelessWidget {
  const DsIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 44,
    this.iconSize = 20,
    this.radius,
    this.color,
    this.fill,
    this.borderColor,
    this.plain = false,
    this.badge = false,
    this.floating = false,
    this.iconWidget,
  });

  final IconData icon;

  /// Tooltip and accessible label.
  final String tooltip;
  final VoidCallback? onPressed;

  /// Drawn size. The touch area is never smaller than 48 dp.
  final double size;
  final double iconSize;
  final double? radius;

  /// Icon colour; faint when disabled.
  final Color? color;
  final Color? fill;
  final Color? borderColor;

  /// No fill and no outline: the (i), the eye in a password field, a close cross.
  final bool plain;

  /// Small attention dot.
  final bool badge;
  final bool floating;

  /// Replaces [icon].
  final Widget? iconWidget;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius corners = BorderRadius.circular(radius ?? AppRadius.md);
    final Color ink = onPressed == null ? c.faint : (color ?? (plain ? c.muted : c.text));
    Widget box = Material(
      color: plain ? Colors.transparent : (fill ?? DsSurface.controlFill(context)),
      shape: RoundedRectangleBorder(
        borderRadius: corners,
        side: plain
            ? BorderSide.none
            : BorderSide(color: borderColor ?? (DsSurface.isRaised(context) ? c.borderStrong : c.border)),
      ),
      child: InkWell(
        borderRadius: corners,
        onTap: onPressed,
        child: SizedBox.square(
          dimension: size,
          child: Center(child: iconWidget ?? Icon(icon, size: iconSize, color: ink)),
        ),
      ),
    );
    if (floating) {
      box = DecoratedBox(
        decoration: BoxDecoration(borderRadius: corners, boxShadow: kFloatShadow),
        child: box,
      );
    }
    if (badge) {
      box = Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          box,
          Positioned(
            right: -3,
            top: -3,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: c.dangerAccent,
                shape: BoxShape.circle,
                border: Border.all(color: c.page, width: 2),
              ),
            ),
          ),
        ],
      );
    }
    return DsTapTarget(
        child: Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: tooltip,
        excludeSemantics: true,
        onTap: onPressed,
        child: box,
      ),
    ));
  }
}
