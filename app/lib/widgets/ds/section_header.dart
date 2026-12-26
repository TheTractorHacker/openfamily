import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'list_row.dart';

/// Section label above a card of rows: 13 / 600, muted, sentence case, on the page gutter
/// (the card's own left edge).
///
/// Keep the title to a short noun phrase (1 to 3 words, no question mark: "Members", "Default").
/// One calm line of context goes in [caption]; anything longer belongs behind an (i) on the
/// row it explains. [trailing] is a count, a small text button or an [InfoHint].
///
/// Spacing: inside a [DsScreen] or [DsSheet] (which put a gap between children) it adds only
/// 4 dp above; in a [DsSettingsList] it brings its own space; elsewhere the full page gutter.
class DsSectionHeader extends StatelessWidget {
  const DsSectionHeader(
    this.title, {
    super.key,
    this.trailing,
    this.caption,
    this.padding,
  });

  /// Overrides the automatic space around it.
  final EdgeInsetsGeometry? padding;

  final String title;
  final Widget? trailing;

  /// One short supporting line under the label.
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final DsRowScope? scope = DsRowScope.maybeOf(context);
    final EdgeInsetsGeometry pad = padding ??
        (scope == null
            ? const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xl, AppSpace.lg, AppSpace.sm)
            : scope.gapped
                ? const EdgeInsets.only(top: AppSpace.xs)
                : const EdgeInsets.only(top: AppSpace.xl, bottom: AppSpace.s10));
    final DsColors c = DsColors.of(context);
    return Padding(
      padding: pad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Semantics(
            header: true,
            child: Row(
              children: <Widget>[
                Expanded(child: Text(title, style: AppType.label.copyWith(color: c.muted))),
                if (trailing != null)
                  DefaultTextStyle.merge(style: AppType.helper.copyWith(color: c.muted), child: trailing!),
              ],
            ),
          ),
          if (caption != null) ...<Widget>[
            const SizedBox(height: AppSpace.xs),
            Text(caption!, style: AppType.secondary.copyWith(color: c.muted)),
          ],
        ],
      ),
    );
  }
}

/// A quiet note under a group: 12 / 1.5 muted, on the page gutter. Two or three lines at most;
/// longer text goes behind an (i).
class DsFootnote extends StatelessWidget {
  const DsFootnote(this.text, {super.key, this.padding, this.icon, this.center = false});

  final String text;
  final EdgeInsetsGeometry? padding;

  /// Optional small leading icon (info, lock).
  final IconData? icon;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final DsRowScope? scope = DsRowScope.maybeOf(context);
    final DsColors c = DsColors.of(context);
    final Widget label = Text(
      text,
      textAlign: center ? TextAlign.center : null,
      style: AppType.helper.copyWith(height: 1.5, color: c.muted),
    );
    return Padding(
      padding: padding ??
          (scope == null
              ? const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm)
              : scope.gapped
                  ? EdgeInsets.zero
                  : const EdgeInsets.symmetric(vertical: AppSpace.sm)),
      child: icon == null
          ? (center ? Center(child: label) : label)
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(icon, size: 16, color: c.muted),
                ),
                const SizedBox(width: AppSpace.sm),
                Expanded(child: label),
              ],
            ),
    );
  }
}

/// Bulleted sentences (6 dp grey dots, 13 / 19), as in the long dialogs.
class DsBullets extends StatelessWidget {
  const DsBullets(this.items, {super.key, this.color, this.gap = 6});

  final List<String> items;

  /// Text colour; #d4d4d4 by default.
  final Color? color;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < items.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.only(top: 7),
                  decoration: BoxDecoration(color: c.faint, shape: BoxShape.circle),
                ),
                const SizedBox(width: AppSpace.s10),
                Expanded(
                  child: Text(
                    items[i],
                    style: AppType.secondary.copyWith(height: 19 / 13, color: color ?? c.textSecondary),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// "Circle   Family": a fixed-width muted label and a 13 / 600 value.
class DsFact extends StatelessWidget {
  const DsFact({super.key, required this.label, required this.value, this.labelWidth = 100, this.mono = false});

  final String label;
  final String value;
  final double labelWidth;

  /// Monospace value (a fingerprint).
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final TextStyle line = AppType.secondary.copyWith(height: 19 / 13);
    final bool large = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.4;
    final Widget name = Text(label, style: line.copyWith(color: c.muted));
    final Widget val = Text(
      value,
      style: (mono ? AppType.mono.copyWith(fontSize: 13, height: 19 / 13) : line)
          .copyWith(fontWeight: FontWeight.w600, color: c.text),
    );
    return MergeSemantics(
      child: large
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[name, val])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(width: labelWidth, child: name),
                const SizedBox(width: AppSpace.s10),
                Expanded(child: val),
              ],
            ),
    );
  }
}
