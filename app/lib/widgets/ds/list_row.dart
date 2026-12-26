import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'text.dart';
import 'body.dart';
import 'info_hint.dart';
import 'surface.dart';

/// The side inset of rows and section text, shared by a [DsRowGroup] (its rows)
/// and a [DsSettingsList] (the headers and footnotes between the groups), so
/// a header, a row's icon tile and a footnote all start on one left edge.
/// Outside both, rows keep their old full-bleed gutter.
class DsRowScope extends InheritedWidget {
  const DsRowScope({
    super.key,
    required this.inset,
    this.metrics = DsRowMetrics.settings,
    this.gapped = false,
    this.danger = false,
    required super.child,
  });

  /// Rows of a soft-danger card: every word and icon in the light red of the notice.
  final bool danger;

  /// True in a [DsScreen] or [DsSheet], which already put a gap between their children:
  /// section headers and notes then add almost no space of their own.
  final bool gapped;

  /// Row sizes of the group.
  final DsRowMetrics metrics;

  /// Distance from the group (card) edge to the row content.
  final double inset;

  static DsRowScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DsRowScope>();

  /// 16 dp, 12 dp on a narrow screen or at large text.
  static double insetFor(BuildContext context) => DsListRow.compactFor(context) ? AppSpace.md : AppSpace.lg;

  @override
  bool updateShouldNotify(DsRowScope old) => inset != old.inset || metrics != old.metrics || gapped != old.gapped || danger != old.danger;
}

/// The row sizes the mockups use. Give one to a [DsRowGroup] (all its rows) or to a
/// single [DsListRow].
enum DsRowMetrics {
  /// Settings, Security, About: 56 dp, title 15/20, second line 12/16.
  settings(56, 8, 0, 20 / 15, 12, 16 / 12),

  /// The Circle tab's list: like [settings], with the hairline counted into the 56 dp.
  plain(55, 8, 0, 20 / 15, 12, 16 / 12),

  /// Circle, encryption, processing and sheet rows: 60 dp, title 15/21, second line 13/18, 2 dp apart.
  roomy(59, 11, 2, 21 / 15, 13, 18 / 13),

  /// Alert, inbox and check-in rows: 64 dp, second line 12/17, 2 dp apart.
  event(63, 10, 2, 1.35, 12, 1.4);

  const DsRowMetrics(this.minHeight, this.vertical, this.gap, this.titleLine, this.detailSize, this.detailLine);

  final double minHeight;
  final double vertical;
  final double gap;
  final double titleLine;
  final double detailSize;
  final double detailLine;

  TextStyle get title => AppType.body.copyWith(height: titleLine);
  TextStyle get detail => AppType.helper.copyWith(fontSize: detailSize, height: detailLine);

  /// The row's own space around its words, and around a tile, toggle or button in it. A 44 dp
  /// control fits a 56 dp settings row, so there it does not make the row taller.
  Widget words(Widget child) => Padding(padding: EdgeInsets.symmetric(vertical: vertical), child: child);
  Widget control(Widget child) => this == settings || this == plain ? child : words(child);
}

/// Joins the short facts of a row's second line with a middle dot, skipping empty ones:
/// `dsMeta(['2 people', 'Admin'])` is "2 people · Admin". Keep it to two or three parts
/// that fit one line at normal text size.
String dsMeta(Iterable<String?> parts) =>
    parts.whereType<String>().where((String p) => p.trim().isNotEmpty).join(' \u00B7 ');

/// Standard list row: leading (avatar or icon), title, optional status line,
/// optional trailing widget. At least 56dp tall, wraps instead of clipping
/// when the text is large.
class DsListRow extends StatelessWidget {
  const DsListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.destructive = false,
    this.chevron = false,
    this.semanticLabel,
    this.wash = true,
    this.checked,
    this.expanded,
    this.info,
    this.infoTitle,
    this.value,
    this.valueColor,
    this.metrics,
    this.minHeight,
    this.plainTitle = false,
    this.subtitleColor,
    this.subtitleWidget,
    this.titleTrailing,
  });

  /// Short value at the end of the row ("Alex", "On"), 13 dp muted.
  final String? value;
  final Color? valueColor;

  /// Row sizes; from the [DsRowGroup] when null.
  final DsRowMetrics? metrics;

  /// Overrides the row height (Settings has a few 52 and 70 dp rows).
  final double? minHeight;

  /// Title in regular weight (the rows of the Circle tab).
  final bool plainTitle;
  final Color? subtitleColor;

  /// Replaces [subtitle] with any widget (several lines, a chip).
  final Widget? subtitleWidget;

  /// Sits right after the title, e.g. a small badge.
  final Widget? titleTrailing;

  /// Longer explanation, shown in a bottom sheet from a small (i) button. Keeps [subtitle] to one short line.
  final String? info;

  /// Sheet title; defaults to [title].
  final String? infoTitle;

  /// Non-null makes the row one option of a mutually exclusive group (a radio): the value is whether it is chosen.
  final bool? checked;

  /// Non-null for a row that folds something open under itself: whether it is open.
  final bool? expanded;

  /// Paint the selected tint; false when the parent paints a bigger one.
  final bool wash;

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;
  final bool destructive;

  /// Adds a trailing chevron (navigates somewhere).
  final bool chevron;
  final String? semanticLabel;

  /// Icon tile used as [leading] for settings-style rows.
  /// With [decorative] the tile only decorates (the words say the same), so
  /// a compact row may leave it out. Without it the icon carries meaning
  /// (a device kind, an alert type) and stays.
  static Widget iconTile(BuildContext context, IconData icon, {Color? color, bool decorative = false}) =>
      DsIconTile(icon, color: color, decorative: decorative);

  /// Rows are compact on narrow screens (a folded phone's cover display is
  /// about 344 dp) and at large text: icon tiles drop away and the gutter
  /// shrinks, so the title and the switch get the room.
  static bool compactFor(BuildContext context) =>
      MediaQuery.sizeOf(context).width < 360 ||
      largeText(context);

  @override
  Widget build(BuildContext context) {
    final bool compact = compactFor(context);
    final DsColors c = DsColors.of(context);
    final DsRowScope? scope = DsRowScope.maybeOf(context);
    final DsRowMetrics m = metrics ?? scope?.metrics ?? DsRowMetrics.settings;
    final bool inDanger = scope?.danger ?? false;
    final Color titleColor = inDanger ? c.dangerText : (destructive ? c.dangerLink : c.text);
    final double inset = scope?.inset ?? AppSpace.lg;
    final Widget? lead = compact && leading is DsIconTile && (leading as DsIconTile).decorative ? null : leading;
    final Widget titleText = Text(
      title,
      style: m.title.copyWith(color: titleColor, fontWeight: plainTitle ? FontWeight.w400 : null),
    );
    return Semantics(
      button: onTap != null,
      selected: selected,
      checked: checked,
      expanded: expanded,
      inMutuallyExclusiveGroup: checked == null ? null : true,
      label: semanticLabel,
      container: true,
      child: Material(
        color: selected && wash ? c.accentSoft : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight ?? m.minHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: Row(
                children: <Widget>[
                  if (lead != null) ...<Widget>[
                    m.control(lead),
                    const SizedBox(width: AppSpace.md),
                  ],
                  Expanded(
                    child: m.words(Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (titleTrailing == null)
                          titleText
                        else
                          Row(children: <Widget>[
                            Flexible(child: titleText),
                            const SizedBox(width: AppSpace.sm),
                            titleTrailing!,
                          ]),
                        if (subtitleWidget != null) ...<Widget>[
                          SizedBox(height: m.gap),
                          subtitleWidget!,
                        ] else if (subtitle != null) ...<Widget>[
                          SizedBox(height: m.gap),
                          Text(subtitle!, style: m.detail.copyWith(color: subtitleColor ?? (inDanger ? c.dangerText : c.muted))),
                        ],
                      ],
                    )),
                  ),
                  if (value != null) ...<Widget>[
                    const SizedBox(width: AppSpace.md),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
                      child: Text(
                        value!,
                        textAlign: TextAlign.end,
                        style: AppType.secondary.copyWith(color: valueColor ?? c.muted),
                      ),
                    ),
                  ],
                  if (trailing != null) ...<Widget>[
                    const SizedBox(width: AppSpace.md),
                    // Never let a trailing chip squeeze the title away at
                    // large text sizes.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * 0.45,
                      ),
                      child: m.control(trailing!),
                    ),
                  ],
                  if (info != null) ...<Widget>[
                    const SizedBox(width: AppSpace.s10),
                    InfoHint(title: infoTitle ?? title, body: info!),
                  ],
                  if (chevron) ...<Widget>[
                    SizedBox(width: info == null ? AppSpace.md : AppSpace.s10),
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

/// Colours of a [DsIconTile].
enum DsTileTone { neutral, accent, danger, warning, info }

/// The rounded icon square at the start of a row: 36 dp, radius 10, #222224 with a 20 dp
/// icon. Use [size] 40 (radius 12) or 44 where the mockup does.
class DsIconTile extends StatelessWidget {
  const DsIconTile(
    this.icon, {
    super.key,
    this.color,
    this.decorative = false,
    this.tone = DsTileTone.neutral,
    this.size = 36,
    this.iconSize,
    this.radius,
    this.fill,
  });

  final IconData icon;

  /// Icon colour; the tone's own colour by default (#d4d4d4 for neutral).
  final Color? color;

  /// Purely decorative: compact rows may leave it out.
  final bool decorative;
  final DsTileTone tone;
  final double size;
  final double? iconSize;
  final double? radius;
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool inDanger = DsRowScope.maybeOf(context)?.danger ?? false;
    final (Color bg, Color fg) = switch (tone) {
      DsTileTone.danger when inDanger => (c.dangerTile, c.dangerText),
      DsTileTone.neutral => (c.raised, c.textSecondary),
      DsTileTone.accent => (c.accentSoft, c.accentInk),
      DsTileTone.danger => (c.dangerSoft, c.dangerLink),
      DsTileTone.warning => (c.warningSoft, c.warningAccent),
      DsTileTone.info => (c.infoSoft, c.infoAccent),
    };
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill ?? bg,
        borderRadius: BorderRadius.circular(
            radius ?? (size >= 56 ? AppRadius.lg : size >= 48 ? AppRadius.button : size >= 40 ? AppRadius.md : AppRadius.tile)),
      ),
      child: Icon(icon, size: iconSize ?? (size >= 56 ? 28 : 20), color: color ?? fg),
    );
  }
}

/// A settings row: title, at most one short line, optional (i) with the long text. Same widget as [DsListRow].
typedef SettingRow = DsListRow;

/// The list card: #171717, outline, radius 16, rows separated by inset hairlines. Sits on
/// the page gutter (see [DsSettingsList]); its rows use [DsRowScope.insetFor] so every
/// row inside starts on the same left edge.
class DsRowGroup extends StatelessWidget {
  const DsRowGroup({
    super.key,
    required this.children,
    this.metrics = DsRowMetrics.settings,
    this.nested = false,
    this.inset,
    this.dividers = true,
    this.danger = false,
  });

  final List<Widget> children;

  /// Row sizes for all rows of the card.
  final DsRowMetrics metrics;

  /// The slightly lighter card used inside a bottom sheet (#1d1d1f).
  final bool nested;

  /// Side inset of the rows; 16 by default, 14 where the mockup's card has `padding:0 14px`.
  final double? inset;
  final bool dividers;

  /// Soft-danger card around a destructive row.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final double side = (inset ?? DsRowScope.insetFor(context)) + 1;
    return DsRowScope(
      inset: side,
      metrics: metrics,
      danger: danger,
      child: DsSurface(
        child: Material(
          color: danger ? c.dangerSoft : (nested ? c.nested : c.card),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            side: BorderSide(color: danger ? c.dangerBorder : c.border),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < children.length; i++) ...<Widget>[
                  if (i > 0 && dividers) Divider(height: 1, indent: side, endIndent: side, color: c.divider),
                  // The mockups count the hairline into the minimum height of a row, so the last row
                  // (which has none) starts 1 dp taller; settings rows are 56 plus the hairline.
                  if (i == children.length - 1 && metrics != DsRowMetrics.settings)
                    ConstrainedBox(constraints: BoxConstraints(minHeight: metrics.minHeight + 1), child: children[i])
                  else
                    children[i],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One option of a "pick one" group of rows: a radio mark, the option's name, at most one
/// short line under it and, for the long explanation, the (i) [info] sheet. Put several in a
/// [DsRowGroup]. The chosen row shows the filled mark AND is announced as checked; there is no
/// heavy coloured card around it. A null [onTap] disables the row (read-only).
class DsRadioRow extends StatelessWidget {
  const DsRadioRow({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.info,
    this.infoTitle,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback? onTap;
  final String? info;
  final String? infoTitle;

  @override
  Widget build(BuildContext context) {
    return DsListRow(
      title: title,
      subtitle: subtitle,
      checked: selected,
      selected: selected,
      wash: false,
      onTap: onTap,
      info: info,
      infoTitle: infoTitle,
      leading: DsRadioMark(selected: selected, enabled: onTap != null),
    );
  }
}

/// The 22 dp radio mark: a lime ring with a dark centre when chosen, a grey outline when not.
class DsRadioMark extends StatelessWidget {
  const DsRadioMark({super.key, required this.selected, this.enabled = true});

  final bool selected;

  /// A quieter mark when the choice is read-only.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return ExcludeSemantics(
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected ? c.onAccent : null,
          border: Border.all(
            color: selected ? (enabled ? c.accent : c.faint) : c.faint,
            width: selected ? 6 : 2,
          ),
        ),
      ),
    );
  }
}

/// The 22 dp check box square.
class DsCheckMark extends StatelessWidget {
  const DsCheckMark({super.key, required this.checked});

  final bool checked;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return ExcludeSemantics(
      child: Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: checked ? c.accent : null,
          borderRadius: BorderRadius.circular(6),
          border: checked ? null : Border.all(color: c.faint, width: 2),
        ),
        child: checked ? Icon(OrbIcons.checkW30, size: 16, color: c.onAccent) : null,
      ),
    );
  }
}

/// "I understand..." : check box with a 14 / 600 sentence, the whole line toggles.
class DsCheckRow extends StatelessWidget {
  const DsCheckRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String label;
  final String? subtitle;
  final bool value;

  /// Null disables the row.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final ValueChanged<bool>? cb = onChanged;
    return Semantics(
      container: true,
      checked: value,
      enabled: cb != null,
      child: MergeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: cb == null ? null : () => cb(!value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kMinTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  DsCheckMark(checked: value),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(label, style: AppType.text.copyWith(fontWeight: FontWeight.w600, color: c.text)),
                        if (subtitle != null) ...<Widget>[
                          const SizedBox(height: AppSpace.xxs),
                          Text(subtitle!, style: AppType.helper.copyWith(height: 1.5, color: c.muted)),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A radio option drawn as its own card (circle type, processing mode): radius 14, lime
/// outline when chosen. [child] shows under a hairline inside the chosen card.
class DsChoiceCard extends StatelessWidget {
  const DsChoiceCard({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.child,
  });

  final String title;
  final String? subtitle;
  final bool selected;

  /// Null makes it read-only.
  final VoidCallback? onTap;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Color fill = DsSurface.isRaised(context) ? (selected ? c.card : c.raised) : c.card;
    return Material(
      color: fill,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.button),
        side: BorderSide(color: selected ? c.accentInk : c.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Semantics(
            container: true,
            button: onTap != null,
            checked: selected,
            inMutuallyExclusiveGroup: true,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: EdgeInsets.fromLTRB(15, 15, 15, child == null ? 15 : AppSpace.s10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    DsRadioMark(selected: selected, enabled: onTap != null),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(title, style: AppType.text.copyWith(fontWeight: FontWeight.w600, color: c.text)),
                          if (subtitle != null) ...<Widget>[
                            const SizedBox(height: AppSpace.xxs),
                            Text(subtitle!, style: AppType.helper.copyWith(height: 1.5, color: c.muted)),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (child != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 0, 15, 15),
              child: DsSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Divider(height: 1, color: c.divider),
                    const SizedBox(height: AppSpace.xs),
                    child!,
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Page body for a settings-style screen: a readable-width scrolling list on the page
/// gutter (16 dp, 12 dp when narrow) holding [DsSectionHeader]s, [DsRowGroup]s, [DsFootnote]s
/// and the odd note. One left edge for all of them. Replaces `ListView(padding: all(20))`.
class DsSettingsList extends StatelessWidget {
  const DsSettingsList({super.key, required this.children, this.listKey, this.controller, this.physics, this.top = AppSpace.sm});

  /// Space above the first item.
  final double top;

  final List<Widget> children;
  final Key? listKey;
  final ScrollController? controller;

  /// For a pull-to-refresh page that must scroll even when short (`AlwaysScrollableScrollPhysics`).
  final ScrollPhysics? physics;

  @override
  Widget build(BuildContext context) {
    final double gutter = DsListRow.compactFor(context) ? AppSpace.md : AppSpace.lg;
    return DsBody(
      child: DsRowScope(
        inset: DsRowScope.insetFor(context),
        child: ListView(
          key: listKey,
          controller: controller,
          physics: physics,
          padding: EdgeInsets.fromLTRB(gutter, top, gutter, AppSpace.pageBottom),
          children: children,
        ),
      ),
    );
  }
}
