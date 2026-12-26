import 'package:flutter/material.dart';

import 'pill_button.dart';

/// Floating control that sits over the map (settings, layers, locate...): the square
/// 44 dp button of the mockups with a soft shadow so it holds on light tiles. The touch
/// area is 48 dp; the tooltip doubles as the accessible label.
class DsMapButton extends StatelessWidget {
  const DsMapButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
    this.iconColor,
    this.badge = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  /// Defaults to the card colour.
  final Color? color;
  final Color? iconColor;

  /// Small attention dot (e.g. unread alerts).
  final bool badge;

  @override
  Widget build(BuildContext context) => DsIconButton(
        icon: icon,
        tooltip: tooltip,
        onPressed: onPressed,
        fill: color,
        color: iconColor,
        badge: badge,
        floating: true,
      );
}
