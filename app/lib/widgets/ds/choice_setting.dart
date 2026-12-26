import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'list_row.dart';
import 'segmented_tabs.dart';

/// One option of a [DsChoiceSetting].
class DsChoice<T> {
  const DsChoice(this.value, this.label, {this.icon});

  final T value;
  final String label;
  final IconData? icon;
}

/// Settings block that picks one of a few values: title, a calm description
/// of the current choice, then the options.
///
/// Normally a segmented control. At large text (over 130%) the segments would
/// squeeze their labels, so the options become full-width rows instead, with
/// a check mark AND the label marking the selected one.
class DsChoiceSetting<T> extends StatelessWidget {
  const DsChoiceSetting({
    super.key,
    required this.title,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.description,
  });

  final String title;
  final String? description;
  final List<DsChoice<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool large = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;
    // Narrow screens (a folded phone's cover display) keep the words and drop
    // the little icons, so three options still fit side by side.
    final bool narrow = MediaQuery.sizeOf(context).width < 400;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.lg,
        AppSpace.sm,
        AppSpace.lg,
        AppSpace.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Semantics(header: true, child: Text(title, style: AppType.body)),
          if (description != null) ...<Widget>[
            const SizedBox(height: AppSpace.xs),
            Text(
              description!,
              style: AppType.secondary.copyWith(color: c.muted),
            ),
          ],
          const SizedBox(height: AppSpace.md),
          if (large)
            DsRowGroup(
              children: <Widget>[
                for (final DsChoice<T> o in options)
                  DsListRow(
                    title: o.label,
                    selected: o.value == selected,
                    leading: o.icon == null
                        ? null
                        : DsListRow.iconTile(context, o.icon!),
                    trailing: o.value == selected
                        ? Icon(OrbIcons.check, size: 20, color: c.accentInk, semanticLabel: 'Selected')
                        : null,
                    onTap: () => onChanged(o.value),
                  ),
              ],
            )
          else
            DsSegmented<T>(
              height: 44,
              options: <T, String>{for (final DsChoice<T> o in options) o.value: o.label},
              icons: narrow
                  ? null
                  : <T, IconData>{
                      for (final DsChoice<T> o in options)
                        if (o.icon != null) o.value: o.icon!,
                    },
              selected: selected,
              onChanged: onChanged,
            ),
        ],
      ),
    );
  }
}
