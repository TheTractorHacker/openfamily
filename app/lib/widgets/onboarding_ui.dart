import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'ds/ds.dart';

/// Small pieces shared by the first-run screens (welcome, server, sign up, circles).

/// The brand pin on a tile in the accent colour.
class OrbitlyTile extends StatelessWidget {
  const OrbitlyTile({super.key, this.size = 72, this.iconSize = 43, this.radius = AppRadius.card});

  final double size;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(radius)),
        child: Icon(OrbIcons.pinBrand, size: iconSize, color: c.onAccent),
      ),
    );
  }
}

/// 14 / 1.5 paragraph; 13 dp and muted with [small].
class DsParagraph extends StatelessWidget {
  const DsParagraph(this.text, {super.key, this.small = false, this.center = false, this.color});

  final String text;
  final bool small;
  final bool center;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Text(
      text,
      textAlign: center ? TextAlign.center : null,
      style: small
          ? AppType.secondary.copyWith(height: 1.5, color: color ?? c.muted)
          : AppType.text.copyWith(color: color ?? c.textSecondary),
    );
  }
}

/// A heading inside a page, read as a header by screen readers.
class DsTitle extends StatelessWidget {
  const DsTitle(this.text, {super.key, this.style = AppType.title, this.center = false});

  final String text;
  final TextStyle style;
  final bool center;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Text(
          text,
          textAlign: center ? TextAlign.center : null,
          style: style.copyWith(color: DsColors.of(context).text),
        ),
      );
}

/// An 18 dp muted icon next to 12 / 1.5 help.
class DsIconNote extends StatelessWidget {
  const DsIconNote(this.icon, this.text, {super.key, this.iconSize = 18, this.gap = AppSpace.s10});

  final IconData icon;
  final String text;
  final double iconSize;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: iconSize, color: c.muted),
        SizedBox(width: gap),
        Expanded(child: Text(text, style: AppType.helper.copyWith(height: 1.5, color: c.muted))),
      ],
    );
  }
}

/// "Already have an account?  Sign in" under the buttons of the sign-in screens.
class AuthSwitchLine extends StatelessWidget {
  const AuthSwitchLine({super.key, required this.question, required this.action, required this.onPressed});

  final String question;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Text(question, style: AppType.secondary.copyWith(color: DsColors.of(context).muted)),
          DsButton.text(label: action, padding: AppSpace.md, onPressed: onPressed),
        ],
      );
}

/// Copies [text] and says so.
Future<void> copyWithNote(BuildContext context, String text, String what) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$what copied')));
  }
}

/// A radio option as its own card that keeps one fill whether chosen or not (the choices of the
/// private-circle and new-circle questions); the accent outline and the mark show the choice.
class RadioCard extends StatelessWidget {
  const RadioCard({super.key, required this.title, required this.selected, required this.onTap, this.subtitle, this.child});

  final String title;
  final String? subtitle;
  final bool selected;

  /// Null makes it read-only.
  final VoidCallback? onTap;

  /// Under a hairline inside the card, with taps of its own (a check box that belongs to the option).
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius r = BorderRadius.circular(AppRadius.button);
    const double side = AppSpace.s14 + 1;
    return Material(
      color: DsSurface.controlFill(context),
      shape: RoundedRectangleBorder(
        borderRadius: r,
        side: BorderSide(color: selected ? c.accentInk : c.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _option(c, r, side),
          if (child != null) ...<Widget>[
            Divider(height: 1, indent: side, endIndent: side, color: c.divider),
            Padding(padding: const EdgeInsets.fromLTRB(side, AppSpace.xs, side, AppSpace.md + 1), child: child),
          ],
        ],
      ),
    );
  }

  Widget _option(DsColors c, BorderRadius r, double side) => Semantics(
        container: true,
        button: onTap != null,
        checked: selected,
        inMutuallyExclusiveGroup: true,
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(side, side, side, child == null ? side : AppSpace.s10),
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
      );
}

/// Title, one line and a [DsToggle]; a tap anywhere on it toggles. For cards that open more under it.
class ToggleHead extends StatelessWidget {
  const ToggleHead({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.titleSize = 15,
  });

  final String title;
  final String subtitle;
  final bool value;

  /// Null disables it.
  final ValueChanged<bool>? onChanged;
  final double titleSize;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final ValueChanged<bool>? cb = onChanged;
    final VoidCallback? tap = cb == null ? null : () => cb(!value);
    return Semantics(
      container: true,
      toggled: value,
      enabled: cb != null,
      label: '$title. $subtitle',
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: AppType.body.copyWith(fontSize: titleSize, height: AppType.normalLine, color: c.text)),
                  Text(subtitle, style: AppType.helper.copyWith(height: 1.5, color: c.muted)),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.md),
            DsToggle(value: value, onChanged: cb),
          ],
        ),
      ),
    );
  }
}

/// A list row with a 40 dp tile, 15 / 600 title and 12 / 1.5 lines under it; 64 dp or taller.
class TileRow extends StatelessWidget {
  const TileRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.done = false,
    this.trailing,
    this.onTap,
    this.chevron = false,
    this.minHeight = 63,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  /// The icon in the accent colour.
  final bool done;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg,
              vertical: AppSpace.sm,
            ),
            child: Row(
              children: <Widget>[
                if (!DsListRow.compactFor(context) || done) ...<Widget>[
                  DsIconTile(icon, size: 40, color: done ? c.accentInk : null),
                  const SizedBox(width: AppSpace.md),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(title, style: AppType.body.copyWith(height: AppType.normalLine, color: c.text)),
                      if (subtitle.isNotEmpty)
                        Text(subtitle, style: AppType.helper.copyWith(height: 1.5, color: c.muted)),
                    ],
                  ),
                ),
                if (trailing != null) ...<Widget>[const SizedBox(width: AppSpace.md), trailing!],
                if (chevron) ...<Widget>[
                  const SizedBox(width: AppSpace.md),
                  Icon(OrbIcons.chevronRight, size: 16, color: c.faint),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The end of a flow: a check in a circle, a heading and a paragraph.
class DoneBlock extends StatelessWidget {
  const DoneBlock({super.key, required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Column(
        children: <Widget>[
          const SizedBox(height: AppSpace.xxxl),
          const DsHeroIcon(OrbIcons.checkW24, iconSize: 40),
          const SizedBox(height: AppSpace.xl),
          DsHeading(title, subtitle: message, center: true, padding: EdgeInsets.zero),
        ],
      );
}

/// A [DsMessage] about a failed action that scrolls itself into view, so it is not missed under
/// the pinned buttons of a short screen or above an open keyboard.
class ErrorMessage extends StatefulWidget {
  const ErrorMessage(this.text, {super.key});

  final String text;

  @override
  State<ErrorMessage> createState() => _ErrorMessageState();
}

class _ErrorMessageState extends State<ErrorMessage> {
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(ErrorMessage old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _reveal();
  }

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      });

  @override
  Widget build(BuildContext context) => DsMessage(widget.text, topGap: 0);
}
