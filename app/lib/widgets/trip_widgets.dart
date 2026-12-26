import 'package:flutter/material.dart';

import '../models/trip.dart';
import '../services/speed_units.dart';
import '../services/trips_service.dart';
import '../theme/app_theme.dart';
import 'drive_kit.dart';
import 'ds/ds.dart';

String tripClock(BuildContext context, DateTime t) =>
    MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(t.toLocal()));

String tripModeLabel(TripMode m) {
  switch (m) {
    case TripMode.driving:
      return 'Driving';
    case TripMode.walking:
      return 'Walking';
    case TripMode.other:
      return 'Other';
  }
}

IconData tripModeIcon(TripMode m) {
  switch (m) {
    case TripMode.driving:
      return OrbIcons.car;
    case TripMode.walking:
      return OrbIcons.walk;
    case TripMode.other:
      return OrbIcons.route;
  }
}

Color _modeColor(BuildContext context, TripMode m) {
  switch (m) {
    case TripMode.driving:
      return DsColors.of(context).isDark
          ? const Color(0xFF7DD3FC)
          : AppColors.sky;
    case TripMode.walking:
      return DsColors.of(context).accentInk;
    case TripMode.other:
      return DsColors.of(context).muted;
  }
}

/// Mode indicator that never relies on color alone: icon plus a text label,
/// and a different outline shape per mode.
class TripModeBadge extends StatelessWidget {
  const TripModeBadge({super.key, required this.mode});

  final TripMode mode;

  @override
  Widget build(BuildContext context) {
    final Color c = _modeColor(context, mode);
    final BorderRadius radius = mode == TripMode.driving
        ? BorderRadius.circular(AppRadius.sm)
        : mode == TripMode.walking
            ? BorderRadius.circular(AppRadius.pill)
            : BorderRadius.circular(AppSpace.xxs);
    return Container(
      constraints: const BoxConstraints(minHeight: 29),
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s10, vertical: AppSpace.xxs),
      decoration: BoxDecoration(
        border: Border.all(color: c, width: 1.5),
        borderRadius: radius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(tripModeIcon(mode), size: 14, color: c),
          const SizedBox(width: 6),
          Text(tripModeLabel(mode), style: inter(12, weight: FontWeight.w700, color: c)),
        ],
      ),
    );
  }
}

/// A short "label / value" pair, for a row of figures that wraps.
class TripStat extends StatelessWidget {
  const TripStat({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      label: '$label: $value',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(value, style: inter(14, weight: FontWeight.w700, color: c.text)),
          Text(label, style: inter(11, color: c.muted)),
        ],
      ),
    );
  }
}

String tripSemanticLabel(BuildContext context, Trip t, UnitSystem u) {
  return '${tripModeLabel(t.mode)} trip, ${tripClock(context, t.startedAt)} to '
      '${tripClock(context, t.endedAt)}, ${u.formatDistance(t.distanceM)}, '
      '${formatTripDuration(t.duration)}, GPS top speed '
      '${u.formatSpeed(t.maxSpeedMps)}, average ${u.formatSpeed(t.avgSpeedMps)}';
}

/// The four figures of a trip, the same on the list card and the detail header. The
/// visible labels are short; a screen reader still hears "Max GPS speed" / "Avg GPS speed".
List<DsStat> tripStats(Trip t, UnitSystem u) {
  final String top = u.formatSpeed(t.maxSpeedMps);
  final String avg = u.formatSpeed(t.avgSpeedMps);
  return <DsStat>[
    DsStat(label: 'Distance', value: u.formatDistance(t.distanceM)),
    DsStat(label: 'Duration', value: formatTripDuration(t.duration)),
    DsStat(label: 'Top speed', value: top, semanticLabel: 'Max GPS speed: $top'),
    DsStat(label: 'Average', value: avg, semanticLabel: 'Avg GPS speed: $avg'),
  ];
}

/// "6:16 PM - 6:53 PM".
String tripTimeRange(BuildContext context, Trip t) =>
    '${tripClock(context, t.startedAt)} - ${tripClock(context, t.endedAt)}';

class TripCard extends StatelessWidget {
  const TripCard({
    super.key,
    required this.trip,
    required this.units,
    required this.onTap,
  });

  final Trip trip;
  final UnitSystem units;

  /// Null for a trip a member's phone shared (no server detail to open).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    // At large text the badge and the time range no longer fit side by side:
    // the time goes on its own line instead of wrapping inside its column.
    final bool stacked = largeText(context);
    final Widget time = Text(tripTimeRange(context, trip), style: inter(13, color: c.text));
    final Widget chevron =
        onTap == null ? const SizedBox.shrink() : Icon(OrbIcons.chevronRight, size: 16, color: c.faint);
    return Semantics(
      container: true,
      button: onTap != null,
      label: tripSemanticLabel(context, trip, units),
      excludeSemantics: true,
      onTap: onTap,
      child: DsCard(
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (stacked) ...<Widget>[
              Row(children: <Widget>[TripModeBadge(mode: trip.mode), const Spacer(), chevron]),
              const SizedBox(height: AppSpace.sm),
              time,
            ] else
              Row(
                children: <Widget>[
                  TripModeBadge(mode: trip.mode),
                  const SizedBox(width: AppSpace.s10),
                  Expanded(child: time),
                  const SizedBox(width: AppSpace.s10),
                  chevron,
                ],
              ),
            const SizedBox(height: AppSpace.md),
            StatGrid(stats: tripStats(trip, units)),
          ],
        ),
      ),
    );
  }
}

/// Message for empty / offline / forbidden / error states, inside a scrolling page.
class TripsMessageView extends StatelessWidget {
  const TripsMessageView({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.onRetry,
  });

  factory TripsMessageView.error(TripsException e, {VoidCallback? onRetry}) {
    switch (e.kind) {
      case TripsFailure.offline:
        return TripsMessageView(
          icon: OrbIcons.cloudOff,
          title: 'You are offline',
          message: 'Trips need a connection to the server. Pull down or '
              'tap Retry once you are back online.',
          onRetry: onRetry,
        );
      case TripsFailure.forbidden:
        return TripsMessageView(
          icon: OrbIcons.lock,
          title: 'Trips are not available',
          message: 'You do not have permission to see this member\'s trips.',
        );
      case TripsFailure.notFound:
        return TripsMessageView(
          icon: OrbIcons.search,
          title: 'Not found',
          message: 'This member or trip is no longer available.',
        );
      case TripsFailure.other:
        return TripsMessageView(
          icon: OrbIcons.errorCircle,
          title: 'Could not load trips',
          message: e.message,
          onRetry: onRetry,
        );
    }
  }

  final IconData icon;
  final String title;
  final String? message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return QuietEmpty(
      icon: icon,
      title: title,
      message: message,
      action: onRetry == null
          ? null
          : DsPillButton.small(label: 'Retry', icon: OrbIcons.refresh, onPressed: onRetry, fontSize: 14),
    );
  }
}

/// Reminder shown wherever speeds appear.
class GpsSpeedNote extends StatelessWidget {
  const GpsSpeedNote({super.key});

  @override
  Widget build(BuildContext context) => const PageNote(
        'GPS speed is an estimate from phone location fixes, not a measured vehicle speed.',
      );
}
