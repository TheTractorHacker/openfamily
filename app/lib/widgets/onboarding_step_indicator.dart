import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// "Step 2 of 6" over a row of 4 dp segments, shown under the page title across the whole
/// onboarding journey (sign-up, permissions, family, invite, locations).
///
/// Progress is shown as segments AND words, so it never relies on colour alone, and the
/// whole thing reads as one semantic value to screen readers. [DsScreen] and [DsPage] place it
/// themselves (`step:`, `totalSteps:`) with [inset] 0; on its own it can still be an
/// [AppBar.bottom].
class OnboardingStepIndicator extends StatelessWidget
    implements PreferredSizeWidget {
  const OnboardingStepIndicator({
    super.key,
    required this.currentStep,
    this.totalSteps,
    this.inset = AppSpace.lg,
  });

  final int currentStep;

  /// Total steps in the journey. Null at a branch point (create vs. join)
  /// where the total depends on the path the user takes next.
  final int? totalSteps;

  /// Side space.
  final double inset;

  @override
  Size get preferredSize => const Size.fromHeight(40);

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final int? total = totalSteps;
    final String label =
        total == null ? 'Step $currentStep' : 'Step $currentStep of $total';
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              label,
              style: AppType.helper.copyWith(height: 15 / 12, fontWeight: FontWeight.w600, color: c.muted),
            ),
            if (total != null) ...<Widget>[
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  for (int i = 1; i <= total; i++) ...<Widget>[
                    if (i > 1) const SizedBox(width: AppSpace.xs),
                    Expanded(
                      child: AnimatedContainer(
                        duration: AppMotion.of(context, AppMotion.fast),
                        height: 4,
                        decoration: BoxDecoration(
                          color: i <= currentStep ? c.accent : c.selected,
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The dots of a swipe-through (walkthrough, permission pages): the current one is a 24 x 8
/// lime pill, the others 8 dp grey dots. Reads as "2 of 4".
class DsPageDots extends StatelessWidget {
  const DsPageDots({super.key, required this.count, required this.index});

  final int count;

  /// Zero-based.
  final int index;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      label: '${index + 1} of $count',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < count; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: AppSpace.sm),
            AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.fast),
              width: i == index ? 24 : 8,
              height: 8,
              decoration: BoxDecoration(
                color: i == index ? c.accent : c.selected,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
