import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Colours of a [DsBadge].
enum DsBadgeTone { neutral, accent, success, warning, danger, info }

/// The mockup badge: a 24 dp pill, 12 / 600, coloured by meaning. The words always carry the
/// meaning, never the colour alone. [large] is the 28 dp one with an icon.
class DsBadge extends StatelessWidget {
  const DsBadge(this.label, {super.key, this.icon, this.tone = DsBadgeTone.neutral, this.large = false});

  final String label;
  final IconData? icon;
  final DsBadgeTone tone;
  final bool large;

  /// Fill and text of a tone.
  static (Color, Color) colors(DsColors c, DsBadgeTone tone) => switch (tone) {
        DsBadgeTone.neutral => (c.selected, c.textSecondary),
        DsBadgeTone.accent => (c.accentSoft, c.accentSoftText),
        DsBadgeTone.success => (const Color(0xFF22C55E).withValues(alpha: 0.14), c.success),
        DsBadgeTone.warning => (c.warningSoft, c.warningText),
        DsBadgeTone.danger => (c.dangerSoft, c.dangerText),
        DsBadgeTone.info => (c.infoAccent.withValues(alpha: 0.14), c.infoText),
      };

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg) = colors(DsColors.of(context), tone);
    return _Pill(label: label, icon: icon, bg: bg, fg: fg, height: large ? 28 : 24);
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.bg, required this.fg, required this.height, this.icon});

  final String label;
  final IconData? icon;
  final Color bg;
  final Color fg;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(minHeight: height),
        padding: EdgeInsets.symmetric(horizontal: height > 24 ? 10 : 9, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(icon, size: 14, color: fg),
              SizedBox(width: height > 24 ? 6 : 4),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.helper.copyWith(fontWeight: FontWeight.w600, color: fg),
              ),
            ),
          ],
        ),
      );
}

/// Small pill showing one glanceable fact (battery, speed, paused...) in any [color].
/// Prefer [DsBadge], whose tones are the mockups' own colours.
class DsStatusChip extends StatelessWidget {
  const DsStatusChip({
    super.key,
    required this.label,
    this.icon,
    this.color = AppColors.statusGrey,
  });

  final String label;
  final IconData? icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    if (color == AppColors.statusGrey) {
      return _Pill(label: label, icon: icon, bg: c.selected, fg: c.textSecondary, height: 24);
    }
    final Color fg = c.isDark ? Color.lerp(color, Colors.white, 0.55)! : Color.lerp(color, Colors.black, 0.45)!;
    return _Pill(
      label: label,
      icon: icon,
      bg: color.withValues(alpha: c.isDark ? 0.2 : 0.14),
      fg: fg,
      height: 24,
    );
  }
}
