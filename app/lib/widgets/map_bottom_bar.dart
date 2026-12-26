import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'ds/pill_button.dart';

/// The fixed bottom control bar, pinned to the very bottom of the map screen.
///
/// It is *always* visible. Layout, left to right:
///
/// * a large, prominent **SOS** button (emergency red but flat at rest,
///   escalating to intense red only during an active SOS countdown),
/// * a **People** destination opening the full-screen family member roster,
/// * **Places** and **Safety** as small square icon buttons,
/// * a **Settings** gear pinned to the bottom-right corner as a distinct
///   corner element.
///
/// The widget is transparent — it renders only the controls — so the map stays
/// full-bleed behind it. Family members live on the dedicated People screen,
/// no longer in a drawer overlapping these controls.
class MapBottomBar extends StatelessWidget {
  const MapBottomBar({
    super.key,
    this.onSos,
    this.onPeople,
    this.onPlaces,
    this.onSafety,
    this.onSettings,
    this.sosIntense = false,
  });

  final VoidCallback? onSos;
  final VoidCallback? onPeople;
  final VoidCallback? onPlaces;
  final VoidCallback? onSafety;
  final VoidCallback? onSettings;

  /// When true, the SOS button escalates to intense red (an active countdown).
  /// The map screen keeps this false; the countdown escalation lives on the
  /// SOS screen. Exposed so a future design that keeps the map visible during
  /// a countdown can wire it to shared state.
  final bool sosIntense;

  /// Height of the SOS button.
  static const double sosHeight = 72;

  /// Total height of the bar (SOS button + 8px vertical padding on each side).
  /// Exposed so the map screen can reserve space and dock controls (e.g. the
  /// `+` FAB) clear of the bar.
  static const double height = sosHeight + 16;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          // Primary cluster: SOS plus People, Places, and Safety. Wrapped in a
          // FittedBox(scaleDown) so this row of
          // controls never overflows off-screen on unusually narrow / landscape
          // viewports — the circles scale down fractionally instead of
          // overflowing, staying tappable.
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Large, dominant SOS button — clearly bigger than the other
                  // controls.
                  _SosButton(onTap: onSos, intense: sosIntense),
                  const SizedBox(width: 12),
                  // People — the dedicated family-member roster.
                  _FloatingIconButton(
                    icon: OrbIcons.people,
                    label: 'People',
                    onTap: onPeople,
                  ),
                  const SizedBox(width: 6),
                  // Places.
                  _FloatingIconButton(
                    icon: OrbIcons.pin,
                    label: 'Places',
                    onTap: onPlaces,
                  ),
                  if (onSafety != null) ...[
                    const SizedBox(width: 6),
                    // Safety — emergency contacts. Hidden when the server
                    // cannot send SMS, because those contacts would not
                    // be notified.
                    _FloatingIconButton(
                      icon: OrbIcons.shield,
                      label: 'Emergency contacts',
                      onTap: onSafety,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const Spacer(),
          // Settings — a square icon button, pinned to the bottom-right
          // corner as a distinct corner element.
          _FloatingIconButton(
            icon: OrbIcons.gear,
            label: 'Settings',
            onTap: onSettings,
          ),
        ],
      ),
    );
  }
}

/// A large, prominent SOS button floating over the map. It is a tall rounded
/// rectangle (not a small circle) so it reads as the dominant control.
///
/// At rest it is emergency red but flat (no glow/elevation), so it is
/// prominent yet not alarming. It escalates to a deeper intense red with a red
/// glow only when [intense] is true — i.e. during an actual SOS countdown.
class _SosButton extends StatelessWidget {
  const _SosButton({this.onTap, this.intense = false});

  final VoidCallback? onTap;
  final bool intense;

  @override
  Widget build(BuildContext context) {
    final Color fill = intense ? AppColors.sosIntenseRed : AppColors.sosRed;
    return Semantics(
      button: true,
      label: 'SOS — send emergency alert',
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.button),
        // At rest: emergency red, flat (no glow/elevation) so it is prominent
        // yet not alarming. Intense: escalate to a deeper red with a red glow.
        elevation: intense ? 8 : 0,
        shadowColor: intense ? AppColors.sosIntenseRed : Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.button),
          onTap: onTap,
          child: Container(
            height: MapBottomBar.sosHeight,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: const Text(
              'SOS',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AppType.family,
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 22,
                height: 1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A square icon button floating over the map (People, Places, Safety, Settings).
class _FloatingIconButton extends StatelessWidget {
  const _FloatingIconButton({
    required this.icon,
    required this.label,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) =>
      DsIconButton(icon: icon, tooltip: label, onPressed: onTap, size: 48, iconSize: 22, floating: true);
}
