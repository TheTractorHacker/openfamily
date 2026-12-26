import '../utils/self_label.dart';
import 'package:flutter/material.dart';

import '../models/member.dart';
import '../services/circle_selection.dart';
import '../services/speed_units.dart';
import '../services/trips_service.dart';
import '../services/weekly_summary_service.dart';
import '../theme/app_theme.dart';
import '../services/e2ee/private_runtime.dart';
import '../services/processing/primary_lanes.dart';
import '../services/processing/processing_source.dart';
import '../services/processing/result_items.dart';
import '../widgets/private_circle_widgets.dart';
import '../widgets/processing_widgets.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';
import '../widgets/member_avatar_bubble.dart';

/// "Weekly summary": this week against last week for each member, with simple
/// bars. Distances and speeds follow the mph / km preference.
class WeeklySummaryScreen extends StatefulWidget {
  const WeeklySummaryScreen({super.key, this.api, this.selfId, this.lanes, this.members = const <Member>[]});

  final WeeklySummaryApi? api;

  /// The circle, for the photos.
  final List<Member> members;

  /// Injected in tests; defaults to the running app's processing lanes.
  final PrimaryLanesLoader? lanes;

  /// The signed-in user, shown as "You".
  final String? selfId;

  @override
  State<WeeklySummaryScreen> createState() => _WeeklySummaryScreenState();
}

class _WeeklySummaryScreenState extends State<WeeklySummaryScreen> {
  WeeklySummary? _data;
  TripsException? _error;
  bool _loading = true;

  // Private circle with processing lanes: who computes whose figures.
  PrimaryLanes? _lanes;
  bool _lanesLoading = false;

  @override
  void initState() {
    super.initState();
    UnitPreferenceService.ensureLoaded();
    PrivateRuntime.primaryPrivate.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    PrivateRuntime.primaryPrivate.removeListener(_reload);
    super.dispose();
  }

  /// The selected circle is a normal one while the primary circle is Private: the plain server summary.
  bool _scopeNormal = false;
  int _laneSeq = 0;

  // The app can learn that the primary circle is Private only after this screen opened.
  void _reload() {
    _laneSeq++;
    _scopeNormal = false;
    _lanesLoading = false;
    if (PrivateRuntime.primaryPrivate.value) {
      _loadLanes();
    } else {
      _load();
    }
  }

  /// Private circle: phone-only members' figures come from their phones (sealed
  /// result items); only server-assisted members are asked from the server.
  Future<void> _loadLanes() async {
    final int seq = ++_laneSeq;
    final String? scope = CircleSelection.activeScope;
    setState(() => _lanesLoading = true);
    bool normal = false;
    try {
      normal = scope != null && await PrivateRuntime.instance.privateTargetFor(scope) == null;
    } catch (_) {}
    PrimaryLanes? l;
    if (!normal) {
      try {
        l = await (widget.lanes ?? () => loadPrimaryLanes(circleId: scope))();
      } catch (_) {}
    }
    if (!mounted || seq != _laneSeq) return;
    setState(() {
      _scopeNormal = normal;
      _lanes = l;
      _lanesLoading = false;
    });
    if (normal || (l != null && l.members.any((MemberProcessing m) => m.origin == ProcessingOrigin.server))) await _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final WeeklySummary d =
          await (widget.api ?? WeeklySummaryService.instance).load();
      if (!mounted) return;
      setState(() {
        _data = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = mapTripsError(e);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: PrivateRuntime.primaryPrivate,
        builder: (BuildContext context, bool isPrivate, _) {
          if (!isPrivate || _scopeNormal) return _buildScreen(context);
          if (_lanesLoading) {
            return const DsScreen(title: 'Weekly summary', backSize: 46, body: Center(child: CircularProgressIndicator()));
          }
          if (_lanes == null) {
            return const DsScreen(
              title: 'Weekly summary',
              backSize: 46,
              body: NotAvailableInPrivate(feature: PrivateFeature.weeklySummary),
            );
          }
          return _buildPrivate(context, _lanes!);
        },
      );

  /// One card per member, from the right source, never silently dropped.
  Widget _buildPrivate(BuildContext context, PrimaryLanes l) {
    return ValueListenableBuilder<UnitSystem>(
          valueListenable: UnitPreferenceService.units,
          builder: (BuildContext context, UnitSystem units, _) {
            final List<MemberProcessing> ms = <MemberProcessing>[
              ...l.members.where((MemberProcessing m) => m.userId == widget.selfId),
              ...l.members.where((MemberProcessing m) => m.userId != widget.selfId),
            ];
            double maxM = 0;
            final Map<String, WeeklyMember?> figures = <String, WeeklyMember?>{};
            for (final MemberProcessing m in ms) {
              final WeeklyMember? w = _figuresFor(m, l);
              figures[m.userId] = w;
              if (w != null) {
                maxM = [maxM, w.current.distanceM, w.previous.distanceM].reduce((double x, double y) => x > y ? x : y);
              }
            }
            return DsScreen(
              title: 'Weekly summary',
              backSize: 46,
              listKey: const Key('weekly-private-list'),
              onRefresh: _loadLanes,
              children: <Widget>[
                _versus(context),
                if (ms.isEmpty)
                  const QuietEmpty(
                      icon: OrbIcons.car,
                      title: 'No members to show yet',
                      message: 'The circle\'s members appear here once this phone has checked the circle\'s settings.'),
                for (final MemberProcessing m in ms) _privateMember(context, m, l, figures[m.userId], units, maxM),
              ],
            );
          },
        );
  }

  Widget _versus(BuildContext context) =>
      Text('This week vs last week', style: inter(13, color: DsColors.of(context).muted));

  Widget _privateMember(BuildContext context, MemberProcessing m, PrimaryLanes l, WeeklyMember? w, UnitSystem units, double maxM) {
    final String name = m.userId == widget.selfId ? selfLabel(l.nameOf(m.userId)) : l.nameOf(m.userId);
    if (w == null) {
      if (m.origin == ProcessingOrigin.server) {
        final DsColors c = DsColors.of(context);
        return DsCard(
          key: Key('weekly-server-missing-${m.userId}'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Row(children: <Widget>[
              Expanded(child: Text(name, style: inter(16, weight: FontWeight.w700, color: c.text))),
              const LaneChip(server: true),
            ]),
            const SizedBox(height: AppSpace.sm),
            Para(_error != null ? 'The server could not be reached.' : 'The server has no figures for $name yet.',
                style: inter(13, line: 1.45, color: c.muted)),
          ]),
        );
      }
      return WaitingForPhoneCard(name: name);
    }
    final bool phone = m.origin == ProcessingOrigin.phone;
    return _MemberCard(
      member: w,
      person: _person(m.userId),
      you: m.userId == widget.selfId,
      name: name,
      units: units,
      maxMeters: maxM,
      badge: LaneChip(server: !phone),
      footer: phone ? ComputedOnPhoneNote(name: name, updatedAt: m.updatedAt) : null,
    );
  }

  WeeklyMember? _figuresFor(MemberProcessing m, PrimaryLanes l) {
    if (m.origin == ProcessingOrigin.server) {
      for (final WeeklyMember w in _data?.members ?? const <WeeklyMember>[]) {
        if (w.userId == m.userId) return w;
      }
      return null;
    }
    if (m.weeks.isEmpty) return null;
    final WeekResult w = m.weeks.first;
    return WeeklyMember(userId: m.userId, name: l.nameOf(m.userId), current: _stat(w.current), previous: _stat(w.previous));
  }

  static WeekStat _stat(WeekFigures f) => WeekStat(
        drives: f.drives,
        distanceM: f.distanceM,
        durationS: f.durationS,
        topSpeedMps: f.topSpeedMps,
        hardBrake: f.hardBrake,
        rapidAccel: f.rapidAccel,
        speeding: f.speeding,
        phoneUse: f.phoneUse,
        score: f.score,
      );

  Member? _person(String id) {
    for (final Member m in widget.members) {
      if (m.id == id) return m;
    }
    return null;
  }

  Widget _buildScreen(BuildContext context) => ValueListenableBuilder<UnitSystem>(
        valueListenable: UnitPreferenceService.units,
        builder: (BuildContext context, UnitSystem units, _) => DsScreen(
          title: 'Weekly summary',
          backSize: 46,
          onRefresh: _load,
          children: _body(context, units),
        ),
      );

  List<Widget> _body(BuildContext context, UnitSystem units) {
    final WeeklySummary? d = _data;
    if (d == null) {
      return <Widget>[
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(AppSpace.xxxl),
            child: Center(child: CircularProgressIndicator()),
          )
        else
          DsErrorState(
            title: 'Could not load the summary',
            message: _error?.message ?? 'Try again.',
            onRetry: _load,
          ),
      ];
    }
    final List<WeeklyMember> members = <WeeklyMember>[
      ...d.members.where((WeeklyMember m) => m.userId == widget.selfId),
      ...d.members.where((WeeklyMember m) => m.userId != widget.selfId),
    ];
    final bool any = members.any(
        (WeeklyMember m) => m.current.drives > 0 || m.previous.drives > 0);
    final double maxM = members.fold<double>(
        0,
        (double a, WeeklyMember m) => [a, m.current.distanceM, m.previous.distanceM]
            .reduce((double x, double y) => x > y ? x : y));
    return <Widget>[
      _versus(context),
      if (_error != null) RetryStrip(message: 'Could not refresh. Showing the last summary.', onRetry: _load),
      if (!any)
        const QuietEmpty(
          icon: OrbIcons.car,
          title: 'No drives yet',
          message: 'Drives from the last two weeks will show up here.',
        )
      else
        for (final WeeklyMember m in members)
          _MemberCard(
            member: m,
            person: _person(m.userId),
            you: m.userId == widget.selfId,
            name: m.userId == widget.selfId ? selfLabel(m.name) : (m.name.isEmpty ? 'Member' : m.name),
            units: units,
            maxMeters: maxM,
          ),
    ];
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({
    required this.member,
    required this.name,
    required this.units,
    required this.maxMeters,
    this.person,
    this.you = false,
    this.badge,
    this.footer,
  });

  final WeeklyMember member;
  final String name;
  final UnitSystem units;
  final double maxMeters;

  /// For the photo; only the letter without it.
  final Member? person;
  final bool you;

  /// Private circles: where these figures were computed.
  final Widget? badge;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final DsColors ds = DsColors.of(context);
    final WeekStat c = member.current;
    final WeekStat p = member.previous;
    final bool large = largeText(context);
    return Semantics(
      container: true,
      label: '$name: ${c.drives} drives, ${units.formatDistance(c.distanceM)} '
          'this week, ${p.drives} drives, ${units.formatDistance(p.distanceM)} '
          'last week',
      child: DsCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                if (person != null)
                  StatusAvatar(member: person!, size: 32, plain: true, fontSize: 13)
                else
                  DsAvatar(name: member.name, id: member.userId, you: you, size: 32, fontSize: 13),
                const SizedBox(width: AppSpace.s10),
                Expanded(child: Text(name, style: inter(16, weight: FontWeight.w700, color: ds.text))),
                if (badge != null && !large) ...<Widget>[Flexible(child: badge!), const SizedBox(width: AppSpace.sm)],
                if (c.score != null && !large)
                  Text('Score ${c.score}', style: inter(15, weight: FontWeight.w700, color: ds.accentInk)),
              ],
            ),
            // Large text: the name keeps the line to itself.
            if (large && c.score != null)
              Text('Score ${c.score}', style: inter(15, weight: FontWeight.w700, color: ds.accentInk)),
            if (large && badge != null) Align(alignment: Alignment.centerLeft, child: badge!),
            const SizedBox(height: AppSpace.s10),
            _BarRow(
              label: 'This week',
              value: tripDistance(units, c.distanceM, total: true),
              detail: '${c.drives} ${c.drives == 1 ? 'drive' : 'drives'}',
              fraction: maxMeters <= 0 ? 0 : c.distanceM / maxMeters,
              color: ds.accent,
            ),
            const SizedBox(height: AppSpace.s10),
            _BarRow(
              label: 'Last week',
              value: tripDistance(units, p.distanceM, total: true),
              detail: '${p.drives} ${p.drives == 1 ? 'drive' : 'drives'}',
              fraction: maxMeters <= 0 ? 0 : p.distanceM / maxMeters,
              color: ds.faint,
            ),
            const SizedBox(height: AppSpace.s10),
            Para(
              'Time driven ${shortDuration(Duration(seconds: c.durationS.round()))}'
              ' (last week ${shortDuration(Duration(seconds: p.durationS.round()))})',
              style: inter(12, line: 1.6, color: ds.muted),
            ),
            Para(
              'Top speed ${units.formatSpeed(c.topSpeedMps)}'
              ' (last week ${units.formatSpeed(p.topSpeedMps)})',
              style: inter(12, line: 1.6, color: ds.muted),
            ),
            const SizedBox(height: AppSpace.s10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                FactChip('Hard braking ${c.hardBrake} (was ${p.hardBrake})'),
                FactChip('Rapid acceleration ${c.rapidAccel} (was ${p.rapidAccel})'),
                FactChip('Speeding ${c.speeding} (was ${p.speeding})'),
                if (c.phoneUse != null) FactChip('Phone use ${c.phoneUse} (was ${p.phoneUse ?? 0})'),
              ],
            ),
            if (footer != null) ...<Widget>[const SizedBox(height: AppSpace.sm), footer!],
          ],
        ),
      ),
    );
  }
}

class _BarRow extends StatelessWidget {
  const _BarRow({
    required this.label,
    required this.value,
    required this.detail,
    required this.fraction,
    required this.color,
  });

  final String label;
  final String value;
  final String detail;
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(label, style: inter(13, color: c.muted)),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                '$value, $detail',
                textAlign: TextAlign.end,
                style: inter(13, weight: FontWeight.w600, color: c.text),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xs),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: ColoredBox(
            color: c.selected,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: fraction.clamp(0.0, 1.0),
                child: Container(
                  key: ValueKey<String>('bar-$label'),
                  height: 8,
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(AppRadius.pill)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
