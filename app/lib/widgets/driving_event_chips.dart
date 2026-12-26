import 'package:flutter/material.dart';

import '../models/trip_report.dart';
import '../services/speed_units.dart';
import '../theme/app_theme.dart';
import 'drive_kit.dart';

/// Icon and tint for each event kind.
IconData eventIcon(DrivingEventKind k) => switch (k) {
  DrivingEventKind.speeding => OrbIcons.gauge,
  DrivingEventKind.hardBrake => OrbIcons.octagonAlert,
  DrivingEventKind.rapidAccel => OrbIcons.bolt,
  DrivingEventKind.phoneUse => OrbIcons.phoneW20,
};

/// One consistent colour per category across the whole Driving area:
/// speeding coral, phone use cyan, rapid acceleration magenta, hard braking
/// amber.
Color eventColor(DrivingEventKind k) => switch (k) {
  DrivingEventKind.speeding => const Color(0xFFFF6B5E),
  DrivingEventKind.hardBrake => const Color(0xFFF7B801),
  DrivingEventKind.rapidAccel => const Color(0xFFE85DE8),
  DrivingEventKind.phoneUse => const Color(0xFF3CC8EE),
};

/// Text in [eventColor]'s tint, readable on a wash of that colour in both themes.
Color eventInk(BuildContext context, DrivingEventKind k) {
  if (!DsColors.of(context).isDark) return Color.lerp(eventColor(k), Colors.black, 0.55)!;
  return k == DrivingEventKind.speeding ? const Color(0xFFFCA5A5) : Color.lerp(eventColor(k), Colors.white, 0.45)!;
}

/// Order the four categories are shown in.
const List<DrivingEventKind> kEventDisplayOrder = <DrivingEventKind>[
  DrivingEventKind.speeding,
  DrivingEventKind.phoneUse,
  DrivingEventKind.rapidAccel,
  DrivingEventKind.hardBrake,
];

/// Dark glyph colour that reads on top of [eventColor].
const Color kEventGlyphInk = Color(0xFF0A0A0A);

/// A solid coloured disc with the category glyph, used by chips, sheets and
/// event rows so every place looks the same.
class EventIconDisc extends StatelessWidget {
  const EventIconDisc({super.key, required this.kind, this.size = 32, this.iconSize});

  final DrivingEventKind kind;
  final double size;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: eventColor(kind), shape: BoxShape.circle),
      child: Icon(eventIcon(kind), size: iconSize ?? size * 0.57, color: kEventGlyphInk),
    );
  }
}

/// The arrow next to a count; nothing when there is no earlier period to compare with.
String trendArrow(Trend t) => switch (t) {
  Trend.fewer => '↓',
  Trend.more => '↑',
  Trend.same => '→',
  Trend.unknown => '',
};

/// "Peak 78 mph" / "Peak 8.1 mph per second" for a trip event, or null.
String? eventMagnitudeText(TripEvent e, UnitSystem u) {
  final double? m = e.magnitude;
  if (m == null) return null;
  if (e.kind == DrivingEventKind.speeding) return 'Peak ${u.formatSpeed(m)}';
  if (e.kind == DrivingEventKind.phoneUse) return phoneUseDetailText(e, u);
  return '${u.speedFromMps(m).toStringAsFixed(1)} ${u.speedLabel} per second';
}

/// "1 incident" / "3 incidents".
String incidentsText(int n) => n == 1 ? '1 incident' : '$n incidents';

/// The four event chips as one row of rounded cards (colour disc, count,
/// trend arrow, label). Two by two when text is very large so labels are
/// never clipped.
class DrivingEventChips extends StatelessWidget {
  const DrivingEventChips({
    super.key,
    required this.report,
    required this.phrase,
    required this.onTap,
  });

  final TripReport report;

  /// "this week" / "last week" for the semantics sentence.
  final String phrase;
  final ValueChanged<DrivingEventKind> onTap;

  @override
  Widget build(BuildContext context) {
    final bool big = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.15;
    final int cols = big ? 2 : 4;
    const double gap = AppSpace.sm;
    const List<DrivingEventKind> kinds = kEventDisplayOrder;
    return Column(
      children: <Widget>[
        for (int r = 0; r < kinds.length; r += cols)
          Padding(
            padding: EdgeInsets.only(top: r == 0 ? 0 : gap),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (int k = r; k < r + cols; k++) ...<Widget>[
                    if (k > r) const SizedBox(width: gap),
                    Expanded(
                      child: DrivingEventChip(
                        kind: kinds[k],
                        count: report.totals.events.of(kinds[k]),
                        previous: report.previousTotals.events.of(kinds[k]),
                        phrase: phrase,
                        compact: cols == 2,
                        onTap: () => onTap(kinds[k]),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class DrivingEventChip extends StatelessWidget {
  const DrivingEventChip({
    super.key,
    required this.kind,
    required this.count,
    required this.previous,
    required this.phrase,
    required this.onTap,
    this.compact = false,
  });

  /// Icon beside the count (wide tiles) instead of stacked above it.
  final bool compact;

  final DrivingEventKind kind;

  /// Null = tracking is off (never shown as zero).
  final int? count;
  final int? previous;
  final String phrase;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Trend trend = trendOf(count, previous);
    final String tText = trendText(trend, previous);
    final String label = count == null
        ? '${kind.label}: off. Tap to learn more.'
        : '${kind.label}: ${incidentsText(count!)} $phrase, $tText. '
            'Tap to learn more.';
    final String arrow = trendArrow(trend);
    final Widget number = count == null
        ? Text('Off', style: inter(14, weight: FontWeight.w700, line: 24 / 14, color: c.text))
        : Padding(
            // The small arrow makes the mockup's line a pixel taller.
            padding: EdgeInsets.only(bottom: arrow.isEmpty ? 0 : 1),
            child: Text.rich(
            TextSpan(
              text: '$count',
              children: <InlineSpan>[
                if (arrow.isNotEmpty)
                  TextSpan(text: ' $arrow', style: inter(11, weight: FontWeight.w700, line: 24 / 11, color: c.muted)),
              ],
            ),
            style: inter(20, weight: FontWeight.w700, line: 24 / 20, color: c.text),
          ));
    final Widget name = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        kind == DrivingEventKind.rapidAccel ? 'Rapid accel' : kind.label,
        maxLines: 1,
        style: inter(11, color: c.muted),
      ),
    );
    return TapCard(
      onTap: onTap,
      label: label,
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 4, vertical: 10),
      child: compact
          ? Row(
              children: <Widget>[
                EventIconDisc(kind: kind, size: 30, iconSize: 17),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[number, Align(alignment: Alignment.centerLeft, child: name)],
                  ),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                EventIconDisc(kind: kind, size: 30, iconSize: 17),
                const SizedBox(height: AppSpace.xs),
                number,
                const SizedBox(height: AppSpace.xs),
                name,
              ],
            ),
    );
  }
}

/// "14 s of use at up to 45 mph" for a phone-use event (no app or content is
/// ever known). Falls back to what the server sent.
String? phoneUseDetailText(TripEvent e, UnitSystem u) {
  final double? sec = e.magnitude;
  if (sec == null) return null;
  final String use = sec < 90
      ? '${sec.round()} s'
      : '${(sec / 60).toStringAsFixed(1)} min';
  final String what = e.activity == 'call' ? 'phone call' : 'screen use';
  final double? v = e.maxSpeedMps;
  return '$use of $what${v == null ? '' : ' at up to ${u.formatSpeed(v)}'}';
}
