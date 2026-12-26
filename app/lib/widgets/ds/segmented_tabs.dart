import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'surface.dart';

/// The mockup segmented control: equal segments in a radius 12 track, the chosen one raised.
/// Generic over the value: `DsSegmented<bool>(options: {true: 'Day', false: 'Week'}, ...)`.
///
/// The track is #171717 with an outline on the page and #0a0a0a inside a card, sheet or
/// dialog. On the map sheet pass [track] `c.nav`, [outlined] false and [height] 34.
/// At large text the segments grow and wrap instead of clipping.
class DsSegmented<T> extends StatelessWidget {
  const DsSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.icons,
    this.height = 38,
    this.fontSize = 13,
    this.track,
    this.outlined = true,
  });

  /// Value to label, in order.
  final Map<T, String> options;
  final T selected;

  /// Null shows the choice but does not let it change.
  final ValueChanged<T>? onChanged;

  /// Optional 16 dp icon per value.
  final Map<T, IconData>? icons;

  /// Height of one segment: 34, 36, 38 or 44 in the mockups.
  final double height;
  final double fontSize;
  final Color? track;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final ValueChanged<T>? cb = onChanged;
    final Duration d = AppMotion.of(context, AppMotion.fast);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: track ?? (DsSurface.isRaised(context) ? c.inset : c.card),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: outlined ? Border.all(color: c.border) : null,
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (final MapEntry<T, String> o in options.entries)
              Expanded(
                child: DsTapTarget(
                    child: Semantics(
                  container: true,
                  button: true,
                  enabled: cb != null,
                  selected: o.key == selected,
                  inMutuallyExclusiveGroup: true,
                  label: o.value,
                  excludeSemantics: true,
                  onTap: cb == null ? null : () => cb(o.key),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: cb == null ? null : () => cb(o.key),
                    child: AnimatedContainer(
                      duration: d,
                      constraints: BoxConstraints(minHeight: height),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs, vertical: AppSpace.xs),
                      decoration: BoxDecoration(
                        color: o.key == selected ? c.selected : c.selected.withValues(alpha: 0),
                        borderRadius: BorderRadius.circular(AppRadius.segment),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (icons?[o.key] != null) ...<Widget>[
                            Icon(icons![o.key], size: 16, color: o.key == selected ? c.text : c.muted),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              o.value,
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.label.copyWith(
                                fontSize: fontSize,
                                color: o.key == selected ? c.text : c.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )),
              ),
          ],
        ),
      ),
    );
  }
}

/// [DsSegmented] over a list of labels and an index (People / Places...), with the page
/// gutter around it. Pass [margin] `EdgeInsets.zero` inside padded content.
class DsSegmentedTabs extends StatelessWidget {
  const DsSegmentedTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.height = 38,
    this.margin = const EdgeInsets.symmetric(horizontal: AppSpace.lg),
    this.track,
    this.outlined = true,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  final double height;
  final EdgeInsetsGeometry margin;
  final Color? track;
  final bool outlined;

  @override
  Widget build(BuildContext context) => Padding(
        padding: margin,
        child: DsSegmented<int>(
          options: <int, String>{for (int i = 0; i < labels.length; i++) i: labels[i]},
          selected: selected,
          onChanged: onChanged,
          height: height,
          track: track,
          outlined: outlined,
        ),
      );
}
