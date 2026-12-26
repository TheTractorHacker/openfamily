import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'pill_button.dart';
import 'surface.dart';

/// The mockup dialog: #171717, outline, radius 20, 20 dp padding, 12 dp between blocks, title
/// 20 / 700, text 14 / 1.5. The body scrolls, so it holds up at 200% text.
///
/// Give a [message] and / or any [children] (facts, bullets, a notice, a text field), then
/// [actions]: stacked, primary first, or side by side with [actionsInRow] (then put the
/// secondary one first, `height: 48`).
class DsDialog extends StatelessWidget {
  const DsDialog({
    super.key,
    required this.title,
    this.message,
    this.children = const <Widget>[],
    this.actions = const <Widget>[],
    this.actionsInRow = false,
    this.icon,
    this.gap = AppSpace.md,
    this.actionsGap,
    this.titleStyle = AppType.title,
    this.insetPadding = const EdgeInsets.all(AppSpace.lg),
    this.padding = const EdgeInsets.all(AppSpace.xl),
  });

  final String title;
  final String? message;
  final List<Widget> children;
  final List<Widget> actions;
  final bool actionsInRow;

  /// Above the title.
  final Widget? icon;
  final double gap;

  /// Space between stacked actions; [gap] when null.
  final double? actionsGap;

  /// [AppType.title] (20); the mockups' form dialogs use [AppType.heading] (18).
  final TextStyle titleStyle;
  final EdgeInsets insetPadding;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool large = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.4;
    final List<Widget> blocks = <Widget>[
      if (icon != null) Align(alignment: AlignmentDirectional.centerStart, child: icon),
      Semantics(header: true, child: Text(title, style: titleStyle.copyWith(color: c.text))),
      if (message != null) Text(message!, style: AppType.text.copyWith(color: c.textSecondary)),
      ...children,
      if (actions.isNotEmpty)
        if (actionsInRow && !large)
          Row(
            children: <Widget>[
              for (int i = 0; i < actions.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: AppSpace.s10),
                Expanded(child: actions[i]),
              ],
            ],
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int i = 0; i < actions.length; i++) ...<Widget>[
                if (i > 0) SizedBox(height: actionsGap ?? gap),
                actions[i],
              ],
            ],
          ),
    ];
    return Dialog(
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: BorderSide(color: c.border),
      ),
      child: DsSurface(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: padding + const EdgeInsets.all(1),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < blocks.length; i++) ...<Widget>[
                  if (i > 0) SizedBox(height: gap),
                  blocks[i],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a [DsDialog] (or any widget) over the mockups' dim.
Future<T?> showDsDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
}) =>
    showDialog<T>(
      context: context,
      barrierColor: DsColors.scrim,
      barrierDismissible: barrierDismissible,
      useRootNavigator: useRootNavigator,
      builder: builder,
    );

/// Confirmation dialog in the design system's voice.
///
/// Use [destructive] for actions that cannot be undone (delete account, log
/// out everywhere, remove a member): the confirm button is red and a warning icon
/// stands over the title, so the stakes are never carried by colour alone.
/// Resolves to true only when the user confirms.
Future<bool> showDsConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) async {
  final bool? ok = await showDsDialog<bool>(
    context,
    builder: (BuildContext c) => DsDialog(
      title: title,
      message: message,
      icon: destructive
          ? Icon(OrbIcons.warning, size: 28, color: DsColors.of(c).dangerAccent, semanticLabel: 'Warning')
          : null,
      actions: <Widget>[
        DsPillButton(
          label: confirmLabel,
          style: destructive ? DsPillStyle.danger : DsPillStyle.filled,
          onPressed: () => Navigator.of(c).pop(true),
        ),
        DsPillButton.secondary(
          label: cancelLabel,
          onPressed: () => Navigator.of(c).pop(false),
        ),
      ],
    ),
  );
  return ok == true;
}
