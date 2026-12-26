import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'text.dart';
import 'pill_button.dart';
import 'surface.dart';

/// What a [DsNotice] says.
enum DsNoticeTone { info, warning, danger, success, neutral }

/// The tinted box with an icon and words: amber warning, red danger, blue information, lime
/// good news, or a neutral card. Radius 16, 14 dp padding, 13 / 1.5 text.
///
/// [title] is optional (bold first line), [message] or [child] is the text, [actions] are
/// buttons under it (36 to 48 dp), [onDismiss] adds the small cross. [live] announces it to
/// screen readers when it appears; [semanticPrefix] is read first ("Error").
class DsNotice extends StatelessWidget {
  const DsNotice({
    super.key,
    this.tone = DsNoticeTone.info,
    this.title,
    this.message,
    this.child,
    this.icon,
    this.showIcon = true,
    this.actions = const <Widget>[],
    this.actionsInRow = false,
    this.onDismiss,
    this.dismissTooltip = 'Dismiss',
    this.onTap,
    this.trailing,
    this.live = false,
    this.semanticPrefix,
    this.strong = false,
    this.padding = const EdgeInsets.all(AppSpace.s14),
    this.radius = AppRadius.lg,
    this.titleSize = 14,
    this.messageSize = 13,
    this.iconSize = 20,
    this.iconGap = AppSpace.s10,
    this.lineHeight = 1.5,
    this.titleGap = 3,
  });

  /// Between the icon and the words (10, or 12 in the wider mockup notices).
  final double iconGap;

  /// Of the message: 1.5, or 19 / 13.
  final double lineHeight;

  /// Between title and message (2 to 4 in the mockups).
  final double titleGap;

  final DsNoticeTone tone;
  final String? title;
  final String? message;

  /// Replaces [message].
  final Widget? child;

  /// The tone's own icon when null.
  final IconData? icon;
  final bool showIcon;
  final List<Widget> actions;

  /// Actions side by side in equal widths instead of stacked.
  final bool actionsInRow;
  final VoidCallback? onDismiss;
  final String dismissTooltip;

  /// Makes the whole box one button.
  final VoidCallback? onTap;

  /// At the end of the first line, e.g. a chevron or a 36 dp amber button.
  final Widget? trailing;
  final bool live;
  final String? semanticPrefix;

  /// The 2 dp solid red outline of the "key changed" alarm.
  final bool strong;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double titleSize;
  final double messageSize;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final (Color bg, Color line, Color text, Color accent, IconData glyph) = switch (tone) {
      DsNoticeTone.info => (c.infoSoft, c.infoBorder, c.infoText, c.infoAccent, OrbIcons.infoDot),
      DsNoticeTone.warning => (c.warningSoft, c.warningBorder, c.warningText, c.warningAccent, OrbIcons.warning),
      DsNoticeTone.danger => (c.dangerSoft, c.dangerBorder, c.dangerText, c.dangerAccent, OrbIcons.errorCircle),
      DsNoticeTone.success => (
          Color.alphaBlend(c.accentSoft, c.card),
          c.accentInk.withValues(alpha: 0.3),
          c.accentSoftText,
          c.accentInk,
          OrbIcons.checkCircle
        ),
      DsNoticeTone.neutral => (c.card, c.border, c.textSecondary, c.muted, OrbIcons.infoDot),
    };
    final bool large = largeText(context, 1.4);
    final bool row = actionsInRow && !large;
    final Widget words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (title != null)
          Text(
            title!,
            style: AppType.body.copyWith(
              fontSize: titleSize,
              height: 20 / titleSize,
              color: tone == DsNoticeTone.neutral ? c.text : text,
            ),
          ),
        if (title != null && (message != null || child != null)) SizedBox(height: titleGap),
        if (child != null)
          DefaultTextStyle.merge(
            style: AppType.secondary.copyWith(fontSize: messageSize, height: lineHeight, color: text),
            child: child!,
          )
        else if (message != null)
          Para(message!, style: AppType.secondary.copyWith(fontSize: messageSize, height: lineHeight, color: text)),
      ],
    );
    final double borderWidth = strong ? 2 : 1;
    Widget body = Padding(
      padding: padding.add(EdgeInsets.all(borderWidth)),
      child: DsSurface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              crossAxisAlignment: title == null && message == null && child == null
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: <Widget>[
                if (showIcon) ...<Widget>[
                  Icon(icon ?? glyph, size: iconSize, color: accent),
                  SizedBox(width: iconGap),
                ],
                Expanded(child: words),
                if (trailing != null) ...<Widget>[const SizedBox(width: AppSpace.sm), trailing!],
                if (onDismiss != null) ...<Widget>[
                  const SizedBox(width: AppSpace.xs),
                  // Room for the cross, which lies over the corner (see below).
                  const SizedBox(width: 32, height: 20),
                ],
              ],
            ),
            if (actions.isNotEmpty) ...<Widget>[
              const SizedBox(height: AppSpace.md),
              if (row)
                Row(
                  children: <Widget>[
                    for (int i = 0; i < actions.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(width: AppSpace.s10),
                      Expanded(child: actions[i]),
                    ],
                  ],
                )
              else
                for (int i = 0; i < actions.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: AppSpace.s10),
                  actions[i],
                ],
            ],
          ],
        ),
      ),
    );
    if (onDismiss != null) {
      // Its 44 dp box hangs into the padding, so it does not push the text down. It belongs to the
      // whole box: inside the row Flutter would drop every touch outside the row's own room.
      final EdgeInsets p = padding.resolve(Directionality.of(context));
      final double end = Directionality.of(context) == TextDirection.ltr ? p.right : p.left;
      body = Stack(
        children: <Widget>[
          body,
          PositionedDirectional(
            end: math.max(2, end + borderWidth - 6),
            top: math.max(2, p.top + borderWidth - 12),
            child: DsIconButton(
              plain: true,
              icon: OrbIcons.close,
              iconSize: 18,
              color: text,
              tooltip: dismissTooltip,
              onPressed: onDismiss,
            ),
          ),
        ],
      );
    }
    final BorderRadius r = BorderRadius.circular(radius);
    if (onTap != null) body = InkWell(onTap: onTap, borderRadius: r, child: body);
    return Semantics(
      container: true,
      liveRegion: live,
      button: onTap != null,
      label: semanticPrefix,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: r,
          side: BorderSide(color: strong ? c.danger : line, width: borderWidth),
        ),
        child: body,
      ),
    );
  }
}

/// The one-line strip over the map ("Location is off   Fix"): 44 dp, radius 12, an 8 dp dot
/// or an icon, and a short amber button.
class DsStrip extends StatelessWidget {
  const DsStrip({
    super.key,
    required this.message,
    this.tone = DsNoticeTone.warning,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.live = true,
  });

  final String message;
  final DsNoticeTone tone;

  /// Replaces the dot.
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final (Color bg, Color line, Color text, Color accent) = switch (tone) {
      DsNoticeTone.info => (c.infoSoft, c.infoBorder, c.infoText, c.infoAccent),
      DsNoticeTone.warning => (c.warningSoft, c.warningBorder, c.warningText, c.warningAccent),
      DsNoticeTone.danger => (c.dangerSoft, c.dangerBorder, c.dangerText, c.dangerAccent),
      DsNoticeTone.success || DsNoticeTone.neutral => (c.card, c.border, c.text, c.accentInk),
    };
    final bool act = actionLabel != null && onAction != null;
    return Semantics(
      container: true,
      liveRegion: live,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(color: line),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: EdgeInsets.fromLTRB(AppSpace.md, AppSpace.xs, act ? AppSpace.xs : AppSpace.md, AppSpace.xs),
            child: Row(
              children: <Widget>[
                if (icon != null)
                  Icon(icon, size: 18, color: accent)
                else
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                  ),
                const SizedBox(width: AppSpace.s10),
                Expanded(child: Text(message, style: AppType.label.copyWith(color: text))),
                if (act) ...<Widget>[
                  const SizedBox(width: AppSpace.sm),
                  DsPillButton(
                    label: actionLabel!,
                    onPressed: onAction,
                    style: tone == DsNoticeTone.warning ? DsPillStyle.amber : DsPillStyle.tonal,
                    height: 36,
                    radius: AppRadius.sm,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
