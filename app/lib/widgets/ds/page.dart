import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'list_row.dart';
import 'notice.dart';
import 'pill_button.dart';
import 'screen.dart';
import 'surface.dart';

/// The older form page: a [DsScreen] whose children bring their own spacing ([gap] 0).
/// New and restyled screens use [DsScreen] directly.
class DsPage extends StatelessWidget {
  const DsPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const <Widget>[],
    this.step,
    this.totalSteps,
    this.showBack = true,
    this.appBarActions,
    this.maxWidth = 600,
    this.gutter = AppSpace.gutter,
    this.gap = 0,
  });

  final String title;
  final List<Widget> children;

  /// Pinned under the body (primary action first).
  final List<Widget> actions;

  /// Onboarding step number; null outside onboarding.
  final int? step;
  final int? totalSteps;

  /// False never shows a back button; true shows it when there is a page to go back to.
  final bool showBack;
  final List<Widget>? appBarActions;
  final double maxWidth;

  /// Left and right space of the page.
  final double gutter;
  final double gap;

  @override
  Widget build(BuildContext context) => DsScreen(
        title: title,
        actions: actions,
        step: step,
        totalSteps: totalSteps,
        showBack: showBack ? null : false,
        trailing: appBarActions ?? const <Widget>[],
        maxWidth: maxWidth,
        gutter: gutter,
        gap: gap,
        topGap: step == null ? AppSpace.md : AppSpace.xxl,
        children: children,
      );
}

/// Heading of a page's content: 24 / 700 over a calmer 14 / 1.5 line. [compact] is the 20 / 700
/// heading of a settings-style flow.
class DsHeading extends StatelessWidget {
  const DsHeading(
    this.title, {
    super.key,
    this.subtitle,
    this.center = false,
    this.compact = false,
    this.padding,
    this.style,
  });

  final String title;
  final String? subtitle;
  final bool center;
  final bool compact;

  /// Space around it: 16 to 20 dp under it by default, none inside a [DsScreen].
  final EdgeInsetsGeometry? padding;

  /// Overrides the title style (the 22 dp and 28 dp headings).
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final TextAlign align = center ? TextAlign.center : TextAlign.start;
    return Padding(
      padding: padding ?? EdgeInsets.only(bottom: compact ? AppSpace.lg : AppSpace.xl),
      child: Column(
        crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: <Widget>[
          Semantics(
            header: true,
            child: Text(
              title,
              textAlign: align,
              style: (style ?? (compact ? AppType.title : AppType.pageTitle.copyWith(height: 1.3))).copyWith(color: c.text),
            ),
          ),
          if (subtitle != null) ...<Widget>[
            SizedBox(height: compact ? 6 : AppSpace.md),
            Text(subtitle!, textAlign: align, style: AppType.text.copyWith(color: c.textSecondary)),
          ],
        ],
      ),
    );
  }
}

enum DsTone { error, success, info }

/// Inline result of an action ("Wrong code"): a [DsNotice] that brings 12 dp of space above
/// and is announced to screen readers when it appears, with the kind of message first.
class DsMessage extends StatelessWidget {
  const DsMessage(this.text, {super.key, this.tone = DsTone.error, this.topGap = AppSpace.md});

  final String text;
  final DsTone tone;

  /// 0 inside a [DsScreen] with gaps.
  final double topGap;

  @override
  Widget build(BuildContext context) {
    // Server messages start in lower case ("invalid verification code").
    final String text = this.text.isEmpty ? this.text : this.text[0].toUpperCase() + this.text.substring(1);
    final (DsNoticeTone kind, String prefix) = switch (tone) {
      DsTone.error => (DsNoticeTone.danger, 'Error'),
      DsTone.success => (DsNoticeTone.success, 'Done'),
      DsTone.info => (DsNoticeTone.info, 'Note'),
    };
    return Semantics(
      liveRegion: true,
      container: true,
      label: '$prefix: $text',
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.only(top: topGap),
        child: DsNotice(tone: kind, message: text),
      ),
    );
  }
}

/// Tappable card option (create / join, etc.): radius 20, at least 88 dp, a 48 dp tile that is
/// lime for the [primary] option and grey otherwise. One semantic button.
class DsOptionCard extends StatelessWidget {
  const DsOptionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.primary = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius r = BorderRadius.circular(AppRadius.card);
    return Semantics(
      button: true,
      label: '$title. $subtitle',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: DsSurface.controlFill(context),
        shape: RoundedRectangleBorder(borderRadius: r, side: BorderSide(color: c.border)),
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 88),
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.lg + 1),
              child: Row(
                children: <Widget>[
                  DsIconTile(
                    icon,
                    size: 48,
                    iconSize: 24,
                    fill: primary ? c.accent : c.raised,
                    color: primary ? c.onAccent : c.text,
                  ),
                  const SizedBox(width: AppSpace.s14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(title, style: AppType.headline.copyWith(color: c.text)),
                        const SizedBox(height: AppSpace.xxs),
                        Text(subtitle, style: AppType.secondary.copyWith(height: 1.5, color: c.muted)),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpace.s14),
                  Icon(OrbIcons.chevronRight, size: 16, color: c.faint),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Primary action that shows progress while [busy]. Use inside
/// [DsPage.actions].
class DsBusyButton extends StatelessWidget {
  const DsBusyButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.style = DsPillStyle.filled,
    this.icon,
    this.height,
  });

  final double? height;
  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final DsPillStyle style;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    if (!busy) {
      return DsPillButton(
        label: label,
        onPressed: onPressed,
        style: style,
        icon: icon,
        height: height,
      );
    }
    return Semantics(
      label: 'Working',
      liveRegion: true,
      child: DsPillButton(
        label: 'Please wait',
        onPressed: null,
        style: style,
        height: height,
        iconWidget: const _SpinningHourglass(),
      ),
    );
  }
}

/// Hourglass that turns over every second. It keeps moving even when the OS
/// asks for reduced motion: it is the only sign that work is in progress.
class _SpinningHourglass extends StatefulWidget {
  const _SpinningHourglass();

  @override
  State<_SpinningHourglass> createState() => _SpinningHourglassState();
}

class _SpinningHourglassState extends State<_SpinningHourglass>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: RotationTransition(
          turns: CurvedAnimation(parent: _c, curve: Curves.easeInOutCubic)
              .drive(Tween<double>(begin: 0, end: 0.5)),
          child: const Icon(OrbIcons.hourglass, size: 20),
        ),
      );
}

/// Shimmer-free skeleton block. Static when the OS asks for reduced motion.
class DsSkeleton extends StatefulWidget {
  const DsSkeleton({super.key, this.width, this.height = 16, this.radius});

  final double? width;
  final double height;
  final double? radius;

  @override
  State<DsSkeleton> createState() => _DsSkeletonState();
}

class _DsSkeletonState extends State<DsSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      _c.stop();
      _c.value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color base = DsColors.of(context).text;
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _c,
        builder: (BuildContext context, Widget? _) => Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: base.withValues(alpha: 0.06 + 0.06 * _c.value),
            borderRadius: BorderRadius.circular(widget.radius ?? AppRadius.sm),
          ),
        ),
      ),
    );
  }
}

/// A column of skeleton list rows; announces "Loading" once.
class DsSkeletonList extends StatelessWidget {
  const DsSkeletonList({super.key, this.rows = 4, this.avatar = true});

  final int rows;
  final bool avatar;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.lg,
          vertical: AppSpace.md,
        ),
        child: Column(
          children: <Widget>[
            for (int i = 0; i < rows; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
                child: Row(
                  children: <Widget>[
                    if (avatar) ...<Widget>[
                      const DsSkeleton(width: 40, height: 40, radius: 20),
                      const SizedBox(width: AppSpace.md),
                    ],
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          DsSkeleton(width: 160, height: 14),
                          SizedBox(height: AppSpace.sm),
                          DsSkeleton(width: 100, height: 11),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
