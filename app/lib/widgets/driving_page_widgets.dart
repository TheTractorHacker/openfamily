import 'dart:math' as math;

import '../utils/self_label.dart';
import 'package:flutter/material.dart';

import '../models/member.dart';
import '../models/trip_report.dart';
import '../services/driving_presence.dart';
import '../services/speed_units.dart';
import '../theme/app_theme.dart';
import 'drive_kit.dart';
import 'driving_event_chips.dart';
import 'ds/ds.dart';
import 'member_avatar_bubble.dart';

/// Corner radius of the cards on the Driving pages.
const double kDriveCardRadius = AppRadius.lg;

/// The card surface of the Driving area as a plain decoration, for the few places that cannot
/// use a [DsCard].
BoxDecoration driveCardDecoration(BuildContext context, {double radius = kDriveCardRadius}) {
  final DsColors c = DsColors.of(context);
  return BoxDecoration(
    color: c.card,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: c.border),
  );
}

// ---------------------------------------------------------------------------
// Times and numbers
// ---------------------------------------------------------------------------

const List<String> _weekdays = <String>[
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];
const List<String> _mon = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "7:52 am" (or 24-hour when the device uses it).
String clockText(BuildContext context, DateTime t) {
  final String s = MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay.fromDateTime(t),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return s.replaceAll(' AM', ' am').replaceAll(' PM', ' pm');
}

/// "Today 7:52 am", "Yesterday 5:10 pm", "Mon Oct 19 5:10 pm".
String driveWhen(BuildContext context, DateTime t, DateTime now) {
  final DateTime day = DateTime(t.year, t.month, t.day);
  final DateTime today = DateTime(now.year, now.month, now.day);
  final int diff = today.difference(day).inDays;
  final String clock = clockText(context, t);
  if (diff == 0) return 'Today $clock';
  if (diff == 1) return 'Yesterday $clock';
  return '${_weekdays[t.weekday - 1]} ${_mon[t.month - 1]} ${t.day} $clock';
}

/// "Mon Oct 19".
String dayText(DateTime d) =>
    '${_weekdays[d.weekday - 1]} ${_mon[d.month - 1]} ${d.day}';

// ---------------------------------------------------------------------------
// Driving now
// ---------------------------------------------------------------------------

/// Members who are driving right now (live speed from the member snapshot).
/// Renders nothing when [driving] is empty.
class DrivingNowStrip extends StatelessWidget {
  const DrivingNowStrip({
    super.key,
    required this.driving,
    required this.selfId,
    required this.units,
    required this.onTap,
  });

  final List<Member> driving;
  final String? selfId;
  final UnitSystem units;
  final ValueChanged<Member> onTap;

  @override
  Widget build(BuildContext context) {
    if (driving.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const DsSectionHeader('Driving now'),
        for (final Member m in driving) ...<Widget>[
          const SizedBox(height: AppSpace.sm),
          _NowRow(
            member: m,
            name: m.id == selfId ? selfLabel(m.name) : m.name,
            units: units,
            onTap: () => onTap(m),
          ),
        ],
      ],
    );
  }
}

class _NowRow extends StatelessWidget {
  const _NowRow({required this.member, required this.name, required this.units, required this.onTap});

  final Member member;
  final String name;
  final UnitSystem units;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final DrivingView view = member.drivingView();
    final double? mps = view.speedMps;
    final String speed = view.isDriving ? view.line(units, separator: ' · ') : 'Driving';
    return TapCard(
      onTap: onTap,
      label: '$name. ${view.isDriving ? view.line(units) : 'Driving'}${mps == null ? '' : ', GPS speed'}. Opens trips.',
      child: Row(
        children: <Widget>[
          StatusAvatar(member: member, size: 44, plain: true, fontSize: 16),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(name, style: inter(15, weight: FontWeight.w600, color: c.text)),
                Text(speed, style: inter(13, color: c.accentInk)),
                if (mps != null) Text('GPS speed', style: inter(11, color: c.muted)),
              ],
            ),
          ),
          Icon(OrbIcons.car, size: 22, color: c.muted),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Header and period navigation
// ---------------------------------------------------------------------------

/// Header of the Driving tab: title, Week / Month and the page's square buttons. On a narrow
/// screen or at large text the switch moves to its own line.
class DrivingHeader extends StatelessWidget {
  const DrivingHeader({super.key, required this.period, required this.onPeriod, this.trailing = const <Widget>[]});

  final String period;
  final ValueChanged<String> onPeriod;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final Widget title = Semantics(
      header: true,
      // One line: "Driving" must never break inside the word.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text('Driving', maxLines: 1, style: AppType.rootTitle.copyWith(color: DsColors.of(context).text)),
      ),
    );
    final Widget mode = DsSegmented<String>(
      options: const <String, String>{'week': 'Week', 'month': 'Month'},
      selected: period,
      height: 36,
      onChanged: onPeriod,
    );
    final List<Widget> end = <Widget>[
      for (final Widget w in trailing) ...<Widget>[const SizedBox(width: AppSpace.sm), w],
    ];
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints box) {
      // The title, the 140 dp switch and about 56 dp for each button.
      if (largeText(context, 1.15) || box.maxWidth < math.max(340, 246 + 56 * trailing.length)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(children: <Widget>[Expanded(child: title), ...end]),
            const SizedBox(height: AppSpace.sm),
            mode,
          ],
        );
      }
      return Row(
        children: <Widget>[
          Expanded(child: title),
          const SizedBox(width: AppSpace.sm),
          SizedBox(width: 140, child: mode),
          ...end,
        ],
      );
    });
  }
}

/// The period chips ("This week", "Last week", "Custom", which opens the date picker), and
/// under them the selected range between a previous and a next button. [canNext] is false at
/// the current period.
class DrivingPeriodBar extends StatelessWidget {
  const DrivingPeriodBar({
    super.key,
    required this.period,
    required this.title,
    required this.caption,
    required this.canNext,
    required this.onPrev,
    required this.onNext,
    required this.onPick,
    this.onThis,
    this.onLast,
    this.gap = AppSpace.sm,
  });

  final String period;

  /// The selected range, e.g. "Oct 19 – 25".
  final String title;

  /// "This week" / "Last week" / null (a custom range is selected).
  final String? caption;
  final bool canNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onPick;

  /// Jump to the current / previous period. Fall back to prev/next when null.
  final VoidCallback? onThis;
  final VoidCallback? onLast;

  /// Between the chips and the range.
  final double gap;

  @override
  Widget build(BuildContext context) {
    final String unit = period == 'month' ? 'month' : 'week';
    final bool custom = caption == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            children: <Widget>[
              DsChoiceChip(
                label: 'This $unit',
                padding: 15,
                selected: caption == 'This $unit',
                onTap: onThis ?? () {},
              ),
              const SizedBox(width: AppSpace.sm),
              DsChoiceChip(
                label: 'Last $unit',
                padding: 15,
                selected: caption == 'Last $unit',
                onTap: onLast ?? onPrev,
              ),
              const SizedBox(width: AppSpace.sm),
              DsChoiceChip(
                label: 'Custom',
                padding: 15,
                // 6 dp to the label where the shared chip leaves 8.
                leading: SizedBox(
                  width: 14,
                  height: 16,
                  child: OverflowBox(
                    maxWidth: 16,
                    alignment: Alignment.centerLeft,
                    child: Icon(OrbIcons.calendar, size: 16, color: DsColors.of(context).text),
                  ),
                ),
                selected: custom,
                semanticLabel: 'Pick a $unit from the calendar',
                onTap: onPick,
              ),
            ],
          ),
        ),
        SizedBox(height: gap),
        Row(
          children: <Widget>[
            DsIconButton(tooltip: 'Previous $unit', icon: OrbIcons.backW18, onPressed: onPrev),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Semantics(
                liveRegion: true,
                label: caption == null ? title : '$caption, $title',
                excludeSemantics: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: inter(15, weight: FontWeight.w600, color: DsColors.of(context).text),
                ),
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            DsIconButton(
              tooltip: canNext ? 'Next $unit' : 'Next $unit (this is the latest)',
              icon: OrbIcons.chevronRightW18,
              onPressed: canNext ? onNext : null,
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Daily chart
// ---------------------------------------------------------------------------

/// The smallest "round" axis maximum (1, 2, 5, 10, 20, 50...) at or above
/// [v]; 1 when there is nothing to draw.
double niceAxisMax(double v) {
  if (v <= 0) return 1;
  double scale = 1;
  while (scale * 10 < v) {
    scale *= 10;
  }
  while (scale > 0.1 && scale > v) {
    scale /= 10;
  }
  for (final double m in <double>[1, 2, 5, 10]) {
    if (m * scale >= v - 1e-9) return m * scale;
  }
  return 10 * scale;
}

/// Distance per day for the period. The longest day fills the plot and the others are drawn to
/// scale against it, each with its own number; tapping a bar selects that day ([onSelect] with
/// null clears it).
class DrivingDaysChart extends StatelessWidget {
  const DrivingDaysChart({
    super.key,
    required this.days,
    required this.units,
    required this.today,
    required this.selected,
    required this.onSelect,
  });

  final List<ReportDay> days;
  final UnitSystem units;
  final DateTime today;
  final DateTime? selected;
  final ValueChanged<DateTime?> onSelect;

  static const double plotHeight = 70;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final List<double> vals = <double>[
      for (final ReportDay d in days) units.distanceFromMeters(d.distanceM),
    ];
    double maxV = 0;
    for (final double v in vals) {
      if (v > maxV) maxV = v;
    }
    final bool month = days.length > 8;
    final DateTime t0 = DateTime(today.year, today.month, today.day);
    final int total = days.fold<int>(0, (int a, ReportDay d) => a + d.drives);

    return DsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            header: true,
            child: Text(
              'Distance per day (${units.distanceLabel})',
              style: inter(15, weight: FontWeight.w700, color: c.text),
            ),
          ),
          Text(
            total == 0 ? 'No drives in this period' : 'Tap a day to list only its drives',
            style: inter(12, color: c.muted),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (int i = 0; i < days.length; i++)
                Expanded(
                  child: _Bar(
                    day: days[i],
                    value: vals[i],
                    frac: maxV <= 0 ? 0 : vals[i] / maxV,
                    isToday: days[i].date == t0,
                    isSelected: selected == days[i].date,
                    label: month
                        ? (days[i].date.day % 7 == 1 ? '${days[i].date.day}' : '')
                        // Large text: "M", or the names run into each other.
                        : largeText(context, 1.4)
                            ? _weekdays[days[i].date.weekday - 1][0]
                            : _weekdays[days[i].date.weekday - 1],
                    units: units,
                    showValue: !month || selected == days[i].date,
                    fill: selected == null || selected == days[i].date
                        ? c.accent
                        : c.accent.withValues(alpha: 0.4),
                    onTap: () => onSelect(selected == days[i].date ? null : days[i].date),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Compact value shown above a bar ("52", "8.4").
String barValueLabel(double v) {
  if (v >= 10) return v.round().toString();
  return v.toStringAsFixed(1);
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.day,
    required this.value,
    required this.frac,
    required this.isToday,
    required this.isSelected,
    required this.label,
    required this.units,
    required this.fill,
    required this.showValue,
    required this.onTap,
  });

  final bool showValue;
  final ReportDay day;
  final double value;
  final double frac;
  final bool isToday;
  final bool isSelected;
  final String label;
  final UnitSystem units;
  final Color fill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final String drives = day.drives == 1 ? '1 drive' : '${day.drives} drives';
    final String sem = '${dayText(day.date)}${isToday ? ', today' : ''}: '
        '${day.drives == 0 ? 'no drives' : '${units.formatDistance(day.distanceM)}, $drives'}'
        '${isSelected ? ', selected' : ''}';
    final double height = frac.clamp(0.06, 1.0);
    return Semantics(
      button: true,
      selected: isSelected,
      label: sem,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Column(
          children: <Widget>[
            // The number above the bar, then the bar.
            Padding(
              padding: EdgeInsets.only(top: MediaQuery.textScalerOf(context).scale(14)),
              child: SizedBox(
                height: DrivingDaysChart.plotHeight,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    if (day.drives > 0)
                      FractionallySizedBox(
                        widthFactor: 0.72,
                        heightFactor: height,
                        child: Center(
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 28),
                            decoration: BoxDecoration(
                              color: fill,
                              borderRadius: BorderRadius.circular(AppRadius.sm - 2),
                              border: isSelected ? Border.all(color: c.text, width: 2) : null,
                            ),
                          ),
                        ),
                      )
                    else
                      FractionallySizedBox(
                        widthFactor: 0.72,
                        child: Center(
                          heightFactor: 1,
                          child: Container(
                            height: 4,
                            constraints: const BoxConstraints(maxWidth: 28),
                            decoration: BoxDecoration(
                              color: isSelected ? c.text : c.selected,
                              borderRadius: BorderRadius.circular(AppSpace.xxs),
                            ),
                          ),
                        ),
                      ),
                    if (day.drives > 0 && showValue)
                      Positioned(
                        left: -8,
                        right: -8,
                        bottom: height * DrivingDaysChart.plotHeight + 2,
                        child: Text(
                          barValueLabel(value),
                          key: ValueKey<String>('bar-value-${day.date.toIso8601String()}'),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          style: inter(11, weight: FontWeight.w700, color: c.text),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: inter(11, weight: isSelected ? FontWeight.w700 : FontWeight.w400, color: isSelected ? c.text : c.muted),
            ),
            const SizedBox(height: 1),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Recent drives
// ---------------------------------------------------------------------------

/// One drive: who, when, distance, duration, top speed and event badges.
class RecentDriveTile extends StatelessWidget {
  const RecentDriveTile({
    super.key,
    required this.trip,
    required this.member,
    required this.name,
    required this.units,
    required this.now,
    required this.onTap,
  });

  final RecentTrip trip;
  final Member member;
  final String name;
  final UnitSystem units;
  final DateTime now;
  final VoidCallback onTap;

  List<Widget> _badges(BuildContext context) {
    final List<Widget> out = <Widget>[];
    for (final DrivingEventKind k in DrivingEventKind.values) {
      final int n = trip.events.of(k) ?? 0;
      if (n == 0) continue;
      out.add(
        TintPill(
          '$n ${k.label.toLowerCase()}',
          icon: k == DrivingEventKind.speeding ? OrbIcons.gaugeW18 : eventIcon(k),
          fill: eventColor(k).withValues(alpha: 0.14),
          ink: eventInk(context, k),
        ),
      );
    }
    return out;
  }

  String _eventSemantics() {
    final List<String> parts = <String>[
      for (final DrivingEventKind k in DrivingEventKind.values)
        if ((trip.events.of(k) ?? 0) > 0)
          '${trip.events.of(k)} ${k.label.toLowerCase()}',
    ];
    return parts.isEmpty ? 'no risky events' : parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final String when = driveWhen(context, trip.startedAt, now);
    final String facts = '${tripDistance(units, trip.distanceM)} · '
        '${shortDuration(trip.duration)} · '
        'top ${units.formatSpeed(trip.maxSpeedMps)}';
    final List<Widget> badges = _badges(context);
    return TapCard(
      onTap: onTap,
      label: '$name, $when. $facts, GPS speed. ${_eventSemantics()}. Opens the trip.',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          StatusAvatar(member: member, size: 36, plain: true, fontSize: 13),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('$name · $when', style: inter(14, weight: FontWeight.w600, color: c.text)),
                Text(facts, style: inter(12, color: c.muted)),
                if (badges.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: badges),
                ],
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

// ---------------------------------------------------------------------------
// Notices
// ---------------------------------------------------------------------------

/// A calm inline card: icon, title, message and an optional action. Meaning
/// is in the words, not the tint.
class DrivingNoticeCard extends StatelessWidget {
  const DrivingNoticeCard({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.warning = false,
  });

  final IconData icon;
  final String title;
  final String? message;

  /// Alone it is one wide button; with [secondaryLabel] the two stand side by side.
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// Amber icon instead of the accent: something is off.
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      child: DsCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, size: 20, color: warning ? c.warningAccent : c.accentInk),
                const SizedBox(width: AppSpace.s10),
                Expanded(child: Text(title, style: inter(15, weight: FontWeight.w700, color: c.text))),
              ],
            ),
            if (message != null) ...<Widget>[
              const SizedBox(height: AppSpace.sm),
              Para(message!, style: inter(13, line: 1.45, color: c.muted)),
            ],
            if (actionLabel != null && secondaryLabel != null) ...<Widget>[
              const SizedBox(height: AppSpace.sm),
              Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.sm,
                children: <Widget>[
                  DsPillButton.small(label: actionLabel!, onPressed: onAction, fontSize: 14, padding: 17),
                  _Outline(label: secondaryLabel!, onPressed: onSecondary),
                ],
              ),
            ] else if (actionLabel != null) ...<Widget>[
              const SizedBox(height: AppSpace.sm),
              DsPillButton.small(label: actionLabel!, onPressed: onAction, fontSize: 14, height: 46),
            ],
          ],
        ),
      ),
    );
  }
}

/// A 44 dp button with only an outline.
class _Outline extends StatelessWidget {
  const _Outline({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => DsSurface(
        // The card's own colour, so only the outline shows.
        raised: false,
        child: DsPillButton.small(label: label, onPressed: onPressed, fontSize: 14, height: 46, padding: 15, style: DsPillStyle.outlined),
      );
}

/// A plain one-line hint under a section.
class DrivingHint extends StatelessWidget {
  const DrivingHint(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => PageNote(text);
}
