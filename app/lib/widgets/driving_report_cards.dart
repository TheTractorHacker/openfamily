import 'package:flutter/material.dart';

import '../models/member.dart';
import '../models/trip_report.dart';
import '../services/speed_units.dart';
import '../theme/app_theme.dart';
import 'drive_kit.dart';
import 'driving_page_widgets.dart' show kDriveCardRadius;
import 'ds/ds.dart';
import 'member_avatar_bubble.dart';

/// "178" / "3.6": the distance without its unit, for the "Total mi" row.
String _distanceNumber(UnitSystem units, double meters) {
  final double v = units.distanceFromMeters(meters);
  return v.toStringAsFixed(v < 10 ? 1 : 0);
}

/// Top speed (with who set it), drives and total distance.
class DrivingSummaryCards extends StatelessWidget {
  const DrivingSummaryCards({
    super.key,
    required this.report,
    required this.units,
    required this.topSpeedMember,
  });

  final TripReport report;
  final UnitSystem units;

  /// The member who set the top speed, or null when unknown.
  final Member? topSpeedMember;

  @override
  Widget build(BuildContext context) {
    final bool big = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;
    final Widget top = _TopSpeedCard(
      mps: report.totals.topSpeedMps,
      units: units,
      member: topSpeedMember,
    );
    final Widget stats = _StatsCard(
      drives: report.totals.drives,
      distanceLabel: 'Total ${units.distanceLabel}',
      distance: _distanceNumber(units, report.totals.distanceM),
    );
    if (big) {
      return Column(
        children: <Widget>[top, const SizedBox(height: AppSpace.sm), stats],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(child: top),
          const SizedBox(width: AppSpace.sm),
          Expanded(child: stats),
        ],
      ),
    );
  }
}

class _TopSpeedCard extends StatelessWidget {
  const _TopSpeedCard({
    required this.mps,
    required this.units,
    required this.member,
  });

  final double? mps;
  final UnitSystem units;
  final Member? member;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final String value = mps == null || mps! <= 0 ? '—' : units.formatSpeed(mps!);
    final String who = member == null ? '' : ', set by ${member!.name}';
    return Semantics(
      container: true,
      label: 'Top speed $value, GPS speed$who',
      excludeSemantics: true,
      child: DsCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: <Widget>[
            if (member != null)
              StatusAvatar(member: member!, size: 40, plain: true, fontSize: 15)
            else
              Icon(OrbIcons.gauge, size: 32, color: c.muted),
            const SizedBox(width: AppSpace.s10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('Top speed', style: inter(12, color: c.muted)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(value, style: inter(20, weight: FontWeight.w700, color: c.text)),
                  ),
                  Text('GPS speed', style: inter(11, color: c.muted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({
    required this.drives,
    required this.distance,
    required this.distanceLabel,
  });

  final int drives;
  final String distance;
  final String distanceLabel;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    Widget line(String label, String value) => Semantics(
          container: true,
          label: '$label: $value',
          excludeSemantics: true,
          child: Row(
            children: <Widget>[
              Expanded(child: Text(label, style: inter(13, color: c.muted))),
              const SizedBox(width: AppSpace.sm),
              Text(value, style: inter(20, weight: FontWeight.w700, color: c.text)),
            ],
          ),
        );
    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          line('Drives', '$drives'),
          const SizedBox(height: AppSpace.sm),
          line(distanceLabel, distance),
        ],
      ),
    );
  }
}

/// One member: avatar, drives and distance, risky-events pill, chevron.
class MemberDrivingCard extends StatelessWidget {
  const MemberDrivingCard({
    super.key,
    required this.report,
    required this.member,
    required this.displayName,
    required this.units,
    required this.onTap,
  });

  final MemberReport report;
  final Member member;
  final String displayName;
  final UnitSystem units;
  final VoidCallback onTap;

  String get _summary => report.drives == 0
      ? 'No drives yet'
      : '${report.drives} ${report.drives == 1 ? 'drive' : 'drives'}'
          ' · ${tripDistance(units, report.distanceM, total: true)}';

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final int risky = report.events.risky;
    final String riskText = report.drives == 0
        ? 'No drives yet'
        : risky == 0
            ? 'No risky events'
            : '$risky risky ${risky == 1 ? 'event' : 'events'}';
    final Widget pill = report.drives == 0
        ? TintPill(riskText, icon: OrbIcons.hourglass, fill: c.selected, ink: c.textSecondary)
        : risky == 0
            ? TintPill.success(context, riskText, icon: OrbIcons.checkCircle)
            : TintPill.warning(context, riskText, icon: OrbIcons.warning);
    final bool speed = report.drives > 0 && (report.topSpeedMps ?? 0) > 0;
    return TapCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      label: '$displayName. $_summary. '
          '${speed ? 'Top speed ${units.formatSpeed(report.topSpeedMps!)}, GPS speed. ' : ''}'
          '$riskText. Opens trips and report.',
      child: Row(
        children: <Widget>[
          StatusAvatar(member: member, size: 48, plain: true, fontSize: 18),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(displayName, style: inter(16, weight: FontWeight.w700, color: c.text)),
                const SizedBox(height: AppSpace.xxs),
                Text(_summary, style: inter(13, color: c.muted)),
                if (speed) ...<Widget>[
                  const SizedBox(height: AppSpace.xxs),
                  Text('Top speed ${units.formatSpeed(report.topSpeedMps!)} (GPS)', style: inter(12, color: c.muted)),
                ],
                const SizedBox(height: 6),
                pill,
              ],
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Icon(OrbIcons.chevronRight, size: 16, color: c.faint),
        ],
      ),
    );
  }
}

/// Members with no drives in the period, collapsed under one row so one busy
/// driver is not buried under empty cards.
class NoDrivesGroup extends StatefulWidget {
  const NoDrivesGroup({super.key, required this.names, required this.children, this.members = const <Member>[]});

  final List<String> names;
  final List<Widget> children;

  /// Whose faces the row shows (the first three).
  final List<Member> members;

  @override
  State<NoDrivesGroup> createState() => _NoDrivesGroupState();
}

class _NoDrivesGroupState extends State<NoDrivesGroup> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final String who = widget.names.join(', ');
    final List<Member> faces = widget.members.take(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TapCard(
          expanded: _open,
          label: 'No drives: $who. ${_open ? 'Collapse' : 'Expand'}.',
          onTap: () => setState(() => _open = !_open),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: <Widget>[
              if (faces.isEmpty)
                Icon(OrbIcons.hourglass, size: 20, color: c.muted)
              else
                SizedBox(
                  width: 36 + (faces.length - 1) * 20,
                  height: 36,
                  child: Stack(
                    children: <Widget>[
                      for (int i = faces.length - 1; i >= 0; i--)
                        Positioned(
                          left: i * 20,
                          child: StatusAvatar(member: faces[i], size: 36, plain: true, fontSize: 13),
                        ),
                    ],
                  ),
                ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('No drives', style: inter(14, weight: FontWeight.w600, color: c.text)),
                    Text(who, style: inter(12, color: c.muted)),
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Icon(_open ? OrbIcons.chevronUp : OrbIcons.chevronDown, size: 18, color: c.faint),
            ],
          ),
        ),
        if (_open)
          for (final Widget child in widget.children)
            Padding(padding: const EdgeInsets.only(top: AppSpace.sm), child: child),
      ],
    );
  }
}

/// Placeholder layout shown while the first report loads.
class DrivingReportSkeleton extends StatelessWidget {
  const DrivingReportSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading driving report',
      liveRegion: true,
      child: const Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: DsSkeleton(height: 96, radius: kDriveCardRadius)),
              SizedBox(width: AppSpace.sm),
              Expanded(child: DsSkeleton(height: 96, radius: kDriveCardRadius)),
              SizedBox(width: AppSpace.sm),
              Expanded(child: DsSkeleton(height: 96, radius: kDriveCardRadius)),
              SizedBox(width: AppSpace.sm),
              Expanded(child: DsSkeleton(height: 96, radius: kDriveCardRadius)),
            ],
          ),
          SizedBox(height: AppSpace.md),
          DsSkeleton(height: 84, radius: kDriveCardRadius),
          SizedBox(height: AppSpace.lg),
          DsSkeleton(height: 190, radius: kDriveCardRadius),
          SizedBox(height: AppSpace.lg),
          DsSkeleton(height: 88, radius: kDriveCardRadius),
          SizedBox(height: AppSpace.md),
          DsSkeleton(height: 88, radius: kDriveCardRadius),
        ],
      ),
    );
  }
}
