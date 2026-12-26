import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// The mockup avatar: a flat circle in the person's colour with one dark letter. For a
/// [Member] use `StatusAvatar(member: m, size: 36, plain: true)`, which also shows the photo;
/// this one is for people who are not a Member object (an invite, a request) and for counts.
///
/// Sizes in the mockups: 32, 36, 40, 44, 48, 52, 56, 72. On the map: [ring] 3 dp #fafafa.
class DsAvatar extends StatelessWidget {
  const DsAvatar({
    super.key,
    required this.name,
    this.id,
    this.you = false,
    this.size = 36,
    this.color,
    this.icon,
    this.ring = 0,
    this.ringColor,
    this.fontSize,
    this.child,
  });

  final String name;

  /// Picks the colour; falls back to [name].
  final String? id;

  /// The signed-in person gets the accent.
  final bool you;
  final double size;
  final Color? color;

  /// Instead of the letter, on a grey circle (unknown person, group).
  final IconData? icon;
  final double ring;
  final Color? ringColor;
  final double? fontSize;

  /// Instead of the letter, e.g. a photo; clipped to the circle.
  final Widget? child;

  /// Letter size the mockups use for a circle of [size].
  static double letterSize(double size) => size >= 56 ? size * 0.39 : size >= 48 ? size * 0.38 : size * 0.375 + 1;

  static String letter(String name) {
    final String t = name.trim();
    return t.isEmpty ? '?' : t.characters.first.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Color fill = color ?? (icon != null ? c.raised : (you ? c.accent : DsColors.person(id ?? name)));
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        clipBehavior: child == null ? Clip.none : Clip.antiAlias,
        decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
        foregroundDecoration: ring == 0
            ? null
            : BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: ringColor ?? const Color(0xFFFAFAFA), width: ring),
              ),
        child: child ??
            (icon != null
                ? Icon(icon, size: size * 0.5, color: c.textSecondary)
                : Text(
                    letter(name),
                    // The circle does not grow with the text, so neither does its letter.
                    textScaler: TextScaler.noScaling,
                    style: AppType.body.copyWith(
                      fontSize: fontSize ?? letterSize(size),
                      height: 1,
                      fontWeight: FontWeight.w700,
                      color: you && color == null ? c.onAccent : const Color(0xFF0A0A0A),
                    ),
                  )),
      ),
    );
  }
}
