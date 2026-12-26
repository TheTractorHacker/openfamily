import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'ds/ds.dart';

/// The amber line over the map ("Your updates may arrive late   Fix"): 46 dp with its outline,
/// radius 12, an 8 dp dot, 13 dp words and a short amber button. It grows when the words need
/// more room. [onTap] makes the words a button too (more about the problem).
class MapStrip extends StatelessWidget {
  const MapStrip({
    super.key,
    required this.message,
    required this.actionLabel,
    required this.onAction,
    this.actionKey,
    this.onTap,
    this.tapHint,
  });

  final String message;
  final String actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;
  final VoidCallback? onTap;

  /// Says to a screen reader what tapping the words does.
  final String? tapHint;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Widget words = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.s14, AppSpace.xs, 0, AppSpace.xs),
        child: Row(
          children: <Widget>[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: c.warningAccent, shape: BoxShape.circle),
            ),
            const SizedBox(width: AppSpace.s10),
            Expanded(
              child: Text(
                message,
                style: AppType.secondary.copyWith(height: AppType.normalLine, color: c.warningText),
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        color: c.warningSoft,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(color: c.warningBorder),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(1, 1, 5, 1),
          child: Row(
            children: <Widget>[
              Expanded(
                child: onTap == null
                    ? words
                    : Semantics(
                        button: true,
                        onTapHint: tapHint,
                        child: InkWell(onTap: onTap, child: words),
                      ),
              ),
              const SizedBox(width: AppSpace.s10),
              DsPillButton(
                key: actionKey,
                label: actionLabel,
                onPressed: onAction,
                style: DsPillStyle.amber,
                height: 36,
                radius: AppRadius.sm,
                padding: AppSpace.s14,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
