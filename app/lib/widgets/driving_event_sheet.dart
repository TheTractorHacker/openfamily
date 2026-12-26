import 'package:flutter/material.dart';

import '../models/member.dart';
import '../models/trip_report.dart';
import '../screens/driving_detection_screen.dart';
import '../services/speed_units.dart';
import '../theme/app_theme.dart';
import 'drive_kit.dart';
import 'driving_event_chips.dart';
import 'ds/ds.dart';
import 'member_avatar_bubble.dart';

/// Shown instead of a count while phone-use tracking is off.
const String phoneUseOffText =
    'Phone use tracking is off. Turn it on in Settings > Driving detection '
    '(experimental: it records screen activity while the car is moving and '
    'cannot tell a driver from a passenger)';

/// "What is <event>?" copy, quoting the thresholds the server used.
String eventExplanation(
  DrivingEventKind k,
  ReportThresholds t,
  UnitSystem u, {
  bool off = false,
}) {
  String accel(double mps2) =>
      '${u.speedFromMps(mps2).toStringAsFixed(1)} ${u.speedLabel} per second';
  return switch (k) {
    DrivingEventKind.speeding =>
      'A speeding event is logged when a drive stays over '
          '${u.formatSpeed(t.speedingMps)} for at least '
          '${t.speedingSeconds} seconds. Brief spikes are ignored.',
    DrivingEventKind.hardBrake =>
      'A hard braking event is logged when the car loses speed faster than '
          '${accel(t.hardBrakeMps2)}, like stopping suddenly for traffic.',
    DrivingEventKind.rapidAccel =>
      'A rapid acceleration event is logged when the car gains speed faster '
          'than ${accel(t.rapidAccelMps2)}, like pulling away from a light '
          'in a hurry.',
    DrivingEventKind.phoneUse =>
      off
          ? phoneUseOffText
          : 'Phone use counts time someone handled the phone while the car '
              'was really moving: the screen was unlocked and the phone was '
              'picked up or tilted, or a call was held to the ear. It does '
              'not count red lights or time parked, the first and last '
              'seconds of a drive, hands-free calls (Bluetooth, Android Auto '
              'or a car kit), or a phone resting in a mount for navigation. '
              'It never sees apps or content and cannot tell a driver from a '
              'passenger, so open a drive to mark "I was a passenger" or '
              'dismiss a false alarm.',
  };
}

/// Opens the explanation sheet for [kind].
Future<void> showDrivingEventSheet(
  BuildContext context, {
  required TripReport report,
  required DrivingEventKind kind,
  required UnitSystem units,
  required String phrase,
  required String Function(MemberReport) nameOf,
  Member Function(MemberReport)? memberOf,
}) {
  return showDsSheet<void>(
    context,
    builder: (BuildContext ctx) => DrivingEventSheet(
      report: report,
      kind: kind,
      units: units,
      phrase: phrase,
      nameOf: nameOf,
      memberOf: memberOf,
    ),
  );
}

class DrivingEventSheet extends StatelessWidget {
  const DrivingEventSheet({
    super.key,
    required this.report,
    required this.kind,
    required this.units,
    required this.phrase,
    required this.nameOf,
    this.memberOf,
  });

  final TripReport report;
  final DrivingEventKind kind;
  final UnitSystem units;
  final String phrase;
  final String Function(MemberReport) nameOf;

  /// For the photo and colour of each person in the list.
  final Member Function(MemberReport)? memberOf;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final int? count = report.totals.events.of(kind);
    final List<MemberReport> who = report.membersWith(kind);
    final bool brakeOrAccel = kind == DrivingEventKind.hardBrake || kind == DrivingEventKind.rapidAccel;
    return DsSheet(
      children: <Widget>[
        // The handle leaves 12 dp; the mockup's disc sits 20 dp under it.
        const DsGap(8),
        Center(child: EventIconDisc(kind: kind, size: 64, iconSize: 34)),
        const DsGap(8),
        Semantics(
          header: true,
          child: Text(kind.label, textAlign: TextAlign.center, style: inter(24, weight: FontWeight.w700, color: c.text)),
        ),
        const DsGap(8),
        Text(
          count == null ? 'Off' : '${incidentsText(count)} $phrase',
          textAlign: TextAlign.center,
          style: inter(14, color: c.muted),
        ),
        if (who.length > 1)
          PlainRows(
            nested: true,
            dividers: false,
            children: <Widget>[
              for (final MemberReport m in who)
                PlainRow(
                  minHeight: 48,
                  title: nameOf(m),
                  titleStyle: inter(14, weight: FontWeight.w600, color: c.text),
                  leading: memberOf == null
                      ? DsAvatar(name: m.name, id: m.userId, size: 32, fontSize: 13)
                      : StatusAvatar(member: memberOf!(m), size: 32, plain: true, fontSize: 13),
                  trailing: Text(incidentsText(m.events.of(kind)!), style: inter(13, color: c.muted)),
                  semanticLabel: '${nameOf(m)}: ${incidentsText(m.events.of(kind)!)}',
                ),
            ],
          ),
        const DsGap(20),
        Semantics(
          header: true,
          child: Text(
            'What is ${kind.label.toLowerCase()}?',
            style: inter(15, weight: FontWeight.w700, color: c.text),
          ),
        ),
        Text(
          eventExplanation(kind, report.thresholds, units, off: count == null),
          style: AppType.text.copyWith(color: c.textSecondary),
        ),
        if (brakeOrAccel || kind == DrivingEventKind.speeding)
          Row(
            children: <Widget>[
              Icon(OrbIcons.infoDot, size: 16, color: c.muted),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  brakeOrAccel
                      ? 'These are estimates from GPS, so a phone in a '
                          'weak signal area can read a little off.'
                      : 'Speeds come from GPS and are estimates.',
                  style: inter(12, color: c.muted),
                ),
              ),
            ],
          ),
        if (count == null)
          DsPillButton.secondary(
            label: 'Open Driving detection',
            height: 54,
            onPressed: () {
              final NavigatorState nav = Navigator.of(context);
              nav.pop();
              nav.push(MaterialPageRoute<void>(
                builder: (_) => const DrivingDetectionScreen(),
              ));
            },
          ),
        DsPillButton(
          label: 'Got it',
          height: 52,
          fontSize: 15,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
