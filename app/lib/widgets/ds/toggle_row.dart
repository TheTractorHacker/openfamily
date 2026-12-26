import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'info_hint.dart';
import 'list_row.dart';
import 'surface.dart';

/// The mockup toggle: a 48 x 28 pill with a 22 dp knob, lime with a dark knob when on,
/// #2a2a2d with a grey knob when off. Null [onChanged] disables it.
class DsToggle extends StatelessWidget {
  const DsToggle({super.key, required this.value, required this.onChanged, this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// Needed when the toggle is not inside a [DsToggleRow].
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final ValueChanged<bool>? cb = onChanged;
    final Duration d = AppMotion.of(context, AppMotion.fast);
    return DsTapTarget(
        child: Semantics(
      container: semanticLabel != null,
      toggled: value,
      enabled: cb != null,
      label: semanticLabel,
      onTap: cb == null ? null : () => cb(!value),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: cb == null ? null : () => cb(!value),
        child: AnimatedContainer(
          duration: d,
          width: 48,
          height: 28,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: value ? c.accent : c.selected,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: AnimatedAlign(
            duration: d,
            alignment: value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
            child: DecoratedBox(
              decoration: BoxDecoration(color: value ? c.onAccent : c.muted, shape: BoxShape.circle),
              child: const SizedBox.square(dimension: 22),
            ),
          ),
        ),
      ),
    ));
  }
}

/// A list row with a trailing [DsToggle]. The whole row toggles.
class DsToggleRow extends StatelessWidget {
  const DsToggleRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.icon,
    this.subtitleColor,
    this.info,
    this.infoTitle,
    this.leading,
    this.metrics,
    this.minHeight,
  });

  /// Longer explanation behind a small (i) button.
  final String? info;
  final String? infoTitle;

  final String title;
  final String? subtitle;

  /// Shown in a [DsIconTile]; use [leading] for anything else.
  final IconData? icon;
  final Widget? leading;
  final bool value;

  /// Null disables the row.
  final ValueChanged<bool>? onChanged;
  final Color? subtitleColor;

  /// Row sizes; from the [DsRowGroup] when null.
  final DsRowMetrics? metrics;
  final double? minHeight;

  @override
  Widget build(BuildContext context) {
    final bool compact = DsListRow.compactFor(context);
    final DsColors c = DsColors.of(context);
    final DsRowScope? scope = DsRowScope.maybeOf(context);
    final DsRowMetrics m = metrics ?? scope?.metrics ?? DsRowMetrics.settings;
    final ValueChanged<bool>? cb = onChanged;
    // One node with the words, the state and the tap: a screen reader says "on" where it can be
    // changed. An (i) button
    // stays a stop of its own, which a MergeSemantics would swallow.
    return Semantics(
      container: true,
      toggled: value,
      enabled: cb != null,
      onTap: cb == null ? null : () => cb(!value),
      child: Opacity(
        opacity: cb == null ? 0.6 : 1,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            excludeFromSemantics: true,
            onTap: cb == null ? null : () => cb(!value),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minHeight ?? m.minHeight),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: scope?.inset ?? AppSpace.lg),
                child: Row(
                  children: <Widget>[
                    if (leading != null) ...<Widget>[
                      m.control(leading!),
                      const SizedBox(width: AppSpace.md),
                    ] else if (icon != null && !compact) ...<Widget>[
                      m.control(DsIconTile(icon!)),
                      const SizedBox(width: AppSpace.md),
                    ],
                    Expanded(
                      child: m.words(Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(title, style: m.title.copyWith(color: c.text)),
                          if (subtitle != null) ...<Widget>[
                            SizedBox(height: m.gap),
                            Text(subtitle!, style: m.detail.copyWith(color: subtitleColor ?? c.muted)),
                          ],
                        ],
                      )),
                    ),
                    if (info != null) ...<Widget>[
                      const SizedBox(width: AppSpace.s10),
                      InfoHint(title: infoTitle ?? title, body: info!),
                    ],
                    SizedBox(width: info == null ? AppSpace.md : AppSpace.s10),
                    ExcludeSemantics(child: DsToggle(value: value, onChanged: cb)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
