import 'package:flutter/material.dart';

import '../services/e2ee/private_runtime.dart';
import '../theme/app_theme.dart';
import 'ds/ds.dart';

/// Small chip shown on the map/circle header of a Private (end-to-end
/// encrypted) circle. Honest wording: members' phones can read positions, the
/// server cannot.
class PrivateCircleBadge extends StatelessWidget {
  const PrivateCircleBadge({super.key, this.compact = false, this.serverMember = false, this.serverAssist = false});

  /// Trusted-server mode: the server holds a key too, so say so instead of
  /// "End-to-end encrypted".
  final bool serverMember;

  /// Per-member processing is on (lanes circle): members who chose the server
  /// lane are readable by the server, so "End-to-end encrypted" for the whole
  /// circle would be wrong. Say "Private" plus "server helps" instead.
  final bool serverAssist;

  /// Icon plus short label only (for tight rows).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      label: serverMember
          ? 'Private circle with a trusted server member. The Orbitly server can read locations in this circle.'
          : serverAssist
              ? 'Private circle with server help. The server can read the data of members who use the server; '
                  'members who keep data on their phone stay end-to-end encrypted.'
              : 'End-to-end encrypted circle. The server cannot read locations in this circle.',
      excludeSemantics: true,
      child: Container(
        key: const ValueKey<String>('private-circle-badge'),
        constraints: const BoxConstraints(minHeight: 28),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpace.xs),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(color: c.borderStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(serverMember || serverAssist ? OrbIcons.server : OrbIcons.lock, size: 14, color: c.accentInk),
            const SizedBox(width: 6),
            // Short words: the chip sits under the circle switcher and must never push into it.
            Flexible(
              child: Text(
                serverMember
                    ? (compact ? 'Server can read' : 'Server can read (trusted server)')
                    : serverAssist
                        ? 'Private + server'
                        : (compact ? 'Encrypted' : 'End-to-end encrypted'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.helper.copyWith(fontWeight: FontWeight.w600, color: c.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The features that need the server to read positions. In a Private circle
/// each shows an explicit "not available" state instead of an empty or broken
/// screen.
enum PrivateFeature {
  trips('Trips', 'Trips are built on the server from every location point. In a Private circle the server cannot read them.'),
  drivingReport('Driving report', 'The driving report is computed on the server from location points. It is not available in a Private circle yet.'),
  weeklySummary('Weekly summary', 'The weekly summary is computed on the server from location history. It is not available in a Private circle yet.'),
  adminMap('Admin map', 'The administrator map shows positions the server holds. A Private circle holds none, so it never appears there.'),
  dawarich('Dawarich export', 'Dawarich export forwards positions from the server. It is not available for a Private circle in this release.'),
  serverPlaces('Server place alerts', 'Arrival and departure alerts for a Private circle are worked out on each person\'s phone instead of the server.');

  const PrivateFeature(this.title, this.explanation);
  final String title;
  final String explanation;
}

/// "Not available in Private circles" placeholder for a whole screen or panel.
class NotAvailableInPrivate extends StatelessWidget {
  const NotAvailableInPrivate({super.key, required this.feature, this.circleName});

  final PrivateFeature feature;
  final String? circleName;

  @override
  Widget build(BuildContext context) => DsEmptyState(
        icon: OrbIcons.lock,
        titleKey: const ValueKey<String>('not-available-title'),
        title: '${feature.title} is not available in Private circles',
        message: circleName == null ? feature.explanation : '${feature.explanation}\n\nCircle: $circleName',
      );
}

/// Shows [builder] normally, or the explicit "not available" state while the
/// primary circle is Private (these screens are computed by the server from
/// plaintext positions, which a Private circle does not have).
class PrivateFeatureGate extends StatelessWidget {
  const PrivateFeatureGate({super.key, required this.feature, required this.builder});

  final PrivateFeature feature;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: PrivateRuntime.primaryPrivate,
      builder: (BuildContext context, bool isPrivate, _) {
        if (!isPrivate) return builder(context);
        return DsScreen(title: feature.title, body: NotAvailableInPrivate(feature: feature));
      },
    );
  }
}

/// Shown when a Private circle's per-person processing choices could not be
/// read just now (offline, keys still loading). Never claims the feature does
/// not exist: it says what happened and offers a retry.
class LanesUnavailable extends StatelessWidget {
  const LanesUnavailable({super.key, required this.title, this.onRetry, this.detail, this.actionLabel, this.onAction});

  final String title;
  final VoidCallback? onRetry;

  /// What went wrong, when known (replaces the generic line).
  final String? detail;

  /// An extra button next to Try again (for example, open Encryption keys).
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => DsErrorState(
        icon: OrbIcons.cloudOff,
        titleKey: const ValueKey<String>('lanes-unavailable-title'),
        title: title,
        message: detail ?? 'Try again in a moment. Your data is not affected.',
        onRetry: onRetry,
        secondLabel: actionLabel,
        secondIcon: OrbIcons.key,
        onSecond: onAction,
      );
}
