import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../models/member.dart';
import '../theme/app_theme.dart';
import '../utils/member_status.dart' show formatClock;
import 'circle_widgets.dart' show kCircleIcons;
import 'ds/ds.dart';
import 'member_avatar_bubble.dart';

/// Pieces the circle, encryption and processing pages share on top of the design system.

/// A section label of these pages: 13 / 600 on an 18 dp line, 20 dp under the last block and
/// 8 dp over the next one (the mockups' `margin: 8px 0 -4px` in a 12 dp column). Spread it
/// into the children of a [DsScreen].
List<Widget> circleSection(String title) => <Widget>[
      const DsGap(20),
      CircleSectionLabel(title),
      const DsGap(8),
    ];

class CircleSectionLabel extends StatelessWidget {
  const CircleSectionLabel(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Text(
          title,
          style: AppType.label.copyWith(height: 18 / 13, color: DsColors.of(context).muted),
        ),
      );
}

/// Quiet running text on the page: 13 / 19 muted.
class CircleNote extends StatelessWidget {
  const CircleNote(this.text, {super.key, this.center = false, this.color, this.line = 19});

  final String text;
  final bool center;
  final Color? color;

  /// Line height in dp at normal text size.
  final double line;

  @override
  Widget build(BuildContext context) => Text(
        text,
        textAlign: center ? TextAlign.center : null,
        style: AppType.secondary.copyWith(height: line / 13, color: color ?? DsColors.of(context).muted),
      );
}

/// The decorative icon tile of a row, left out on narrow screens and at large text.
Widget? circleTile(BuildContext context, IconData icon, {DsTileTone tone = DsTileTone.neutral, Color? color}) =>
    DsListRow.compactFor(context) ? null : DsIconTile(icon, tone: tone, color: color);

/// Whether a badge at the end of a row (or four digit groups on one line) no longer fits: a narrow
/// screen, or somewhat larger text on a normal phone. The badge's words then go under the title.
bool circleTight(BuildContext context) =>
    DsListRow.compactFor(context) ||
    MediaQuery.sizeOf(context).width / (MediaQuery.textScalerOf(context).scale(16) / 16) < 330;

/// The small raised square button at the end of a page header or a row (#222224, 18 dp icon).
class CircleSquareButton extends StatelessWidget {
  const CircleSquareButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.color});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsIconButton(
      icon: icon,
      iconSize: 18,
      tooltip: tooltip,
      onPressed: onPressed,
      color: color,
      fill: c.raised,
      borderColor: c.borderStrong,
    );
  }
}

/// Avatar of someone in a circle: the roster entry (photo, own colour) when the phone knows
/// them, else their letter.
class CirclePersonAvatar extends StatelessWidget {
  const CirclePersonAvatar({
    super.key,
    required this.id,
    required this.name,
    this.you = false,
    this.size = 36,
    this.fontSize,
    this.roster = const <Member>[],
  });

  final String id;
  final String name;
  final bool you;
  final double size;
  final double? fontSize;
  final List<Member> roster;

  @override
  Widget build(BuildContext context) {
    for (final Member m in roster) {
      if (m.id == id) {
        return StatusAvatar(member: you && !m.isSelf ? m.copyWith(isSelf: true) : m, size: size, plain: true, fontSize: fontSize);
      }
    }
    return DsAvatar(name: name, id: id, you: you, size: size, fontSize: fontSize);
  }
}

/// "3 people", "1 person".
String circlePeople(int n) => '$n ${n == 1 ? 'person' : 'people'}';

/// The icons a circle can have (emoji on the server) as line icons, with their names.
const Map<String, (IconData, String)> _circleGlyphs = <String, (IconData, String)>{
  '\u{1F46A}': (OrbIcons.people, 'Family'),
  '\u{1F3E0}': (OrbIcons.homeRoof, 'Home'),
  '\u{1F46B}': (OrbIcons.friends, 'Friends'),
  '\u{1F393}': (OrbIcons.school, 'School'),
  '\u26BD': (OrbIcons.ball, 'Ball'),
  '\u{1F392}': (OrbIcons.backpack, 'Backpack'),
  '\u{1F436}': (OrbIcons.paw, 'Pet'),
  '\u{1F333}': (OrbIcons.tree, 'Outdoors'),
  '\u2708\uFE0F': (OrbIcons.plane, 'Travel'),
  '\u{1F4BC}': (OrbIcons.briefcase, 'Work'),
  '\u{1F389}': (OrbIcons.party, 'Party'),
  '\u2764\uFE0F': (OrbIcons.heart, 'Heart'),
};

/// Icon tile of a circle: its icon as a line icon, the people glyph without one, or the emoji
/// itself when it is one this app does not draw.
class CircleTile extends StatelessWidget {
  const CircleTile({super.key, required this.circle, this.size = 44, this.accent = true});

  final Circle circle;
  final double size;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final String? emoji = circle.icon;
    final IconData? glyph = emoji == null ? OrbIcons.people : _circleGlyphs[emoji]?.$1;
    if (glyph != null) {
      return DsIconTile(
        glyph,
        size: size,
        iconSize: size >= 44 ? 22 : 20,
        tone: accent ? DsTileTone.accent : DsTileTone.neutral,
      );
    }
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: accent ? c.accentSoft : c.raised,
          borderRadius: BorderRadius.circular(size >= 40 ? AppRadius.md : AppRadius.tile),
        ),
        child: Text(emoji!, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: size * 0.5)),
      ),
    );
  }
}

/// The icon a circle can have (an emoji on the server) as line icons, six in a row.
class CircleIconGrid extends StatelessWidget {
  const CircleIconGrid({super.key, required this.selected, required this.onSelected});

  final String? selected;

  /// Null while the circle is being made.
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints box) {
      // Six across, fewer where a button would get narrower than 48 dp.
      final int n = box.maxWidth >= 6 * 48 + 5 * AppSpace.sm ? 6 : 4;
      final double width = (box.maxWidth - (n - 1) * AppSpace.sm) / n;
      return Wrap(
        spacing: AppSpace.sm,
        runSpacing: AppSpace.sm,
        children: <Widget>[
          for (final String icon in kCircleIcons) SizedBox(width: width - 0.001, child: _button(context, c, icon)),
        ],
      );
    });
  }

  Widget _button(BuildContext context, DsColors c, String icon) {
    final bool on = icon == selected;
    final (IconData, String)? d = _circleGlyphs[icon];
    final VoidCallback? tap = onSelected == null ? null : () => onSelected!(icon);
    final Color color = on ? c.accentInk : c.textSecondary;
    return Semantics(
      container: true,
      button: true,
      selected: on,
      enabled: tap != null,
      label: 'Icon ${d?.$2 ?? icon}',
      excludeSemantics: true,
      onTap: tap,
      child: Material(
        color: on ? c.selected : DsSurface.controlFill(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
          side: BorderSide(color: on ? c.accentInk : c.borderStrong, width: on ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tap,
          child: SizedBox(
            height: 52,
            child: Center(
              child: d == null ? Text(icon, style: const TextStyle(fontSize: 22)) : Icon(d.$1, size: 22, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

/// The (i) at the end of a row, 44 dp and pulled 10 dp into the row's side padding like in the
/// mockups, so its icon lines up with the chevrons. [before] stands left of it ("On").
class CircleRowInfo extends StatelessWidget {
  const CircleRowInfo({super.key, required this.title, required this.body, this.before});

  final String title;
  final String body;
  final Widget? before;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (before != null) ...<Widget>[Flexible(child: before!), const SizedBox(width: AppSpace.md)],
          SizedBox(
            width: 34,
            height: 44,
            child: OverflowBox(
              alignment: AlignmentDirectional.centerStart,
              minWidth: 44,
              maxWidth: 44,
              child: InfoHint(title: title, body: body, size: 44),
            ),
          ),
        ],
      );
}

/// "3:40 pm", or "15:40" on a phone set to the 24 hour clock.
String circleClock(BuildContext context, DateTime t) {
  final DateTime l = t.toLocal();
  if (MediaQuery.alwaysUse24HourFormatOf(context)) {
    return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }
  return formatClock(l);
}

/// The heading that opens a step of a flow: 20 / 26 / 700.
class CircleHeading extends StatelessWidget {
  const CircleHeading(this.text, {super.key, this.line = 26});

  final String text;
  final double line;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Text(text, style: AppType.title.copyWith(height: line / 20, color: DsColors.of(context).text)),
      );
}

/// Title of a card (15 / 21 / 600), the same as a row's.
class CircleCardTitle extends StatelessWidget {
  const CircleCardTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: AppType.body.copyWith(height: 21 / 15, color: DsColors.of(context).text));
}

/// A card that folds: its [title] line is always there, [children] ([gap] apart) only when
/// open. Nothing in a closed card is built, so screen readers do not find it either.
class CircleFoldCard extends StatefulWidget {
  const CircleFoldCard({
    super.key,
    required this.title,
    required this.children,
    this.headerKey,
    this.gap = AppSpace.s10,
    this.headerHeight = 21,
    this.initiallyOpen = false,
  });

  final String title;
  final List<Widget> children;
  final Key? headerKey;
  final double gap;
  final double headerHeight;
  final bool initiallyOpen;

  @override
  State<CircleFoldCard> createState() => _CircleFoldCardState();
}

class _CircleFoldCardState extends State<CircleFoldCard> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsCard(
      padding: EdgeInsets.zero,
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            container: true,
            button: true,
            expanded: _open,
            label: widget.title,
            excludeSemantics: true,
            onTap: () => setState(() => _open = !_open),
            child: InkWell(
              key: widget.headerKey,
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                // The gap to the first child belongs to the button, which keeps it 48 dp tall.
                padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, _open ? widget.gap : AppSpace.lg),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: widget.headerHeight),
                  child: Row(
                    children: <Widget>[
                      Expanded(child: CircleCardTitle(widget.title)),
                      const SizedBox(width: AppSpace.md),
                      Icon(_open ? OrbIcons.chevronUp : OrbIcons.chevronDownW20, size: 18, color: c.muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: dsSpaced(widget.children, widget.gap),
              ),
            ),
        ],
      ),
    );
  }
}

/// Side padding of a small outlined button: the mockups' 14 dp inside a 1 dp outline.
const double kCircleSmallPadding = 15;

/// A text field with the label of these pages: 13 / 600 on an 18 dp line, 8 dp over the box.
class CircleTextField extends StatelessWidget {
  const CircleTextField({
    super.key,
    required this.label,
    required this.controller,
    this.fieldKey,
    this.hint,
    this.minLines,
    this.maxLines = 1,
    this.suffix,
  });

  final String label;
  final TextEditingController controller;
  final Key? fieldKey;
  final String? hint;
  final int? minLines;
  final int? maxLines;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // The field itself carries the name for screen readers.
          ExcludeSemantics(
            child: Text(label, style: AppType.label.copyWith(height: 18 / 13, color: DsColors.of(context).text)),
          ),
          const SizedBox(height: AppSpace.sm),
          DsTextField(
            semanticLabel: label,
            fieldKey: fieldKey,
            controller: controller,
            hint: hint,
            autocorrect: false,
            enableSuggestions: false,
            minLines: minLines,
            maxLines: maxLines,
            suffix: suffix,
          ),
        ],
      );
}

/// Buttons side by side in a card (44 dp), under each other when they do not fit.
class CircleButtonRow extends StatelessWidget {
  const CircleButtonRow({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: AppSpace.s10, runSpacing: AppSpace.sm, children: children);
}
