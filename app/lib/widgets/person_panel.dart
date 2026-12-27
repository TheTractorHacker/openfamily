import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../models/member.dart';
import '../models/trip.dart';
import '../screens/daily_history_screen.dart';
import '../screens/member_profile_screen.dart';
import '../screens/place_alert_rules_screen.dart';
import '../screens/trip_detail_screen.dart';
import '../screens/trips_screen.dart';
import '../screens/weekly_summary_screen.dart';
import '../services/api_client.dart';
import '../services/history_service.dart';
import '../services/location_refresh_service.dart';
import '../services/delivery_status.dart';
import '../services/member_day_service.dart';
import '../services/person_launcher.dart';
import '../services/place_alert_rules_service.dart';
import '../services/speed_units.dart';
import '../services/weekly_summary_service.dart';
import '../theme/app_theme.dart';
import '../utils/member_status.dart';
import '../utils/person_lines.dart';
import 'ago_text.dart';
import 'ds/ds.dart';
import 'live_speed.dart';
import 'map_strip.dart';
import 'member_avatar_bubble.dart';

/// "Updated now" / "Updated 2 min ago", the age of the last report.
String lastUpdatedLabel(DateTime? seen, DateTime now) =>
    seen == null ? 'No location yet' : 'Updated ${agoLabel(seen, now)}';

/// "Since Mon, Nov 2": the Monday that starts [now]'s week.
String weekSinceLabel(DateTime now) {
  final DateTime d = DateTime(now.year, now.month, now.day)
      .subtract(Duration(days: now.weekday - DateTime.monday));
  const List<String> days = <String>[
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', //
  ];
  const List<String> months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', //
  ];
  return 'Since ${days[d.weekday - 1]}, ${months[d.month - 1]} ${d.day}';
}

/// The full person view shown when someone is tapped on the map or in the
/// People list. It is the body of the map's draggable sheet: who and where, the
/// actions (directions, call, message, history), the per-person place-alert switch,
/// today's places and drives, then this week's driving and the way to their trips and
/// profile. The way back floats over the map (see `LocationTabView`).
class PersonPanel extends StatefulWidget {
  const PersonPanel({
    super.key,
    required this.member,
    required this.controller,
    this.selfId,
    this.myPosition,
    this.handle = true,
    this.topInset = 0,
    this.onMessage,
    this.alerts,
    this.weekly,
    this.dayLoader,
    this.requestUpdate,
    this.launcher,
    this.now,
  });

  final Member member;
  final ScrollController controller;

  /// The signed-in user; their own panel hides the person-to-person actions.
  final String? selfId;

  /// Where the signed-in user is, for the distance pill.
  final LatLng? myPosition;
  final bool handle;
  final double topInset;

  /// Opens a conversation with the member; the Message pill is hidden when
  /// this is null and the member has no phone number.
  final VoidCallback? onMessage;

  final MemberPlaceAlertsApi? alerts;
  final WeeklySummaryApi? weekly;
  final MemberDayLoader? dayLoader;
  final Future<void> Function(String memberId)? requestUpdate;
  final UriLauncher? launcher;
  final DateTime? now;

  @override
  State<PersonPanel> createState() => _PersonPanelState();
}

class _PersonPanelState extends State<PersonPanel> {
  bool? _alertsOn;
  bool _alertsBusy = false;
  bool _alertsFailed = false;

  WeeklyMember? _week;
  bool _weekFailed = false;

  MemberDay? _day;
  Object? _dayError;
  bool _dayLoading = true;
  bool _requesting = false;

  bool get _isSelf => widget.selfId != null && widget.selfId == widget.member.id;
  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    UnitPreferenceService.ensureLoaded();
    _loadAll();
  }

  @override
  void didUpdateWidget(PersonPanel old) {
    super.didUpdateWidget(old);
    if (old.member.id != widget.member.id) {
      _alertsOn = null;
      _alertsFailed = false;
      _week = null;
      _weekFailed = false;
      _day = null;
      _loadAll();
    }
  }

  void _loadAll() {
    _loadDay();
    _loadWeek();
    _loadAlerts();
  }

  String get _id => widget.member.id;

  Future<void> _loadAlerts() async {
    if (_isSelf) return;
    final String id = _id;
    try {
      final bool v =
          await (widget.alerts ?? ApiMemberPlaceAlerts.instance).enabled(id);
      if (mounted && id == _id) setState(() => _alertsOn = v);
    } catch (_) {
      // Leave the switch unknown (disabled) rather than guessing, and say so.
      if (mounted && id == _id) setState(() => _alertsFailed = true);
    }
  }

  Future<void> _setAlerts(bool v) async {
    final bool? before = _alertsOn;
    setState(() {
      _alertsOn = v;
      _alertsBusy = true;
    });
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      await (widget.alerts ?? ApiMemberPlaceAlerts.instance)
          .setEnabled(_id, v);
    } catch (_) {
      if (mounted) setState(() => _alertsOn = before);
      messenger.showSnackBar(
          const SnackBar(content: Text('Could not save that. Try again.')));
    }
    if (mounted) setState(() => _alertsBusy = false);
  }

  Future<void> _loadWeek() async {
    final String id = _id;
    try {
      final WeeklySummary s =
          await (widget.weekly ?? WeeklySummaryService.instance).load();
      WeeklyMember? mine;
      for (final WeeklyMember m in s.members) {
        if (m.userId == id) mine = m;
      }
      if (mounted && id == _id) {
        setState(() {
          _week = mine;
          _weekFailed = false;
        });
      }
    } catch (_) {
      if (mounted && id == _id) setState(() => _weekFailed = true);
    }
  }

  Future<void> _loadDay() async {
    final String id = _id;
    setState(() {
      _dayLoading = true;
      _dayError = null;
    });
    try {
      final MemberDay d = widget.dayLoader != null
          ? await widget.dayLoader!(widget.member, _now)
          : await loadMemberDay(widget.member, _now);
      if (!mounted || id != _id) return;
      setState(() {
        _day = d;
        _dayLoading = false;
      });
    } catch (e) {
      if (!mounted || id != _id) return;
      setState(() {
        _dayError = e;
        _dayLoading = false;
      });
    }
  }

  Future<void> _requestUpdate() async {
    if (_requesting) return;
    setState(() => _requesting = true);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    String msg = 'Request sent. The map will update when the phone responds.';
    try {
      if (widget.requestUpdate != null) {
        await widget.requestUpdate!(_id);
      } else {
        final Map<String, dynamic> r = await LocationRefreshService.request(_id);
        msg = switch (r['status']) {
          'cooldown' => 'A recent location request is still cooling down.',
          'coalesced' => 'A location request is already in progress.',
          _ => msg,
        };
      }
    } on ApiException catch (e) {
      msg = e.message;
    } catch (_) {
      msg = 'Could not request a location right now.';
    }
    if (!mounted) return;
    setState(() => _requesting = false);
    messenger.showSnackBar(SnackBar(content: Text(msg)));
  }

  void _push(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  Future<void> _launch(Uri uri, String failure) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final bool ok = await (widget.launcher ?? launchPersonUri)(uri);
    if (!ok) messenger.showSnackBar(SnackBar(content: Text(failure)));
  }

  /// Whole meters between the signed-in user and the member, or null.
  double? get _distanceM {
    final LatLng? a = widget.myPosition;
    final LatLng? b = widget.member.position;
    if (a == null || b == null || _isSelf) return null;
    return const Distance()(a, b);
  }

  @override
  Widget build(BuildContext context) {
    final Member m = widget.member;
    final bool stale = m.status == MemberStatus.stopped && m.position != null;
    return CustomScrollView(
      controller: widget.controller,
      slivers: <Widget>[
        SliverToBoxAdapter(
          child: widget.handle ? const DsDragHandle() : SizedBox(height: widget.topInset),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(AppSpace.lg, 2, AppSpace.lg, DsSheetScaffold.bottomPadding(context)),
          sliver: SliverList(
            delegate: SliverChildListDelegate(<Widget>[
              _header(context),
              if (stale) ...<Widget>[
                const SizedBox(height: AppSpace.s14),
                MapStrip(
                  key: const Key('person_stale_banner'),
                  message: '${m.name}’s location isn’t updating',
                  actionLabel: _requesting ? 'Asking…' : 'Ask to update',
                  actionKey: const Key('person_stale_ask'),
                  onAction: _requesting ? null : _requestUpdate,
                ),
              ],
              const SizedBox(height: AppSpace.s14),
              _actions(context),
              if (!_isSelf) ...<Widget>[
                const SizedBox(height: AppSpace.s14),
                _alertsCard(context),
              ],
              const SizedBox(height: AppSpace.s14 + AppSpace.xs),
              _today(context),
              const SizedBox(height: AppSpace.xl),
              _weekCard(context),
              const SizedBox(height: AppSpace.xl),
              _more(context),
            ]),
          ),
        ),
      ],
    );
  }

  // ---- who and where ------------------------------------------------------

  Widget _header(BuildContext context) {
    final Member m = widget.member;
    final DsColors c = DsColors.of(context);
    final TextStyle meta = AppType.helper.copyWith(height: AppType.normalLine, color: c.muted);
    String updated(DateTime now) => m.position == null && m.lastSeen == null
        ? (DeliveryHints.hintFor(m.id) ?? lastUpdatedLabel(null, now))
        : dsMeta(<String?>[
            // Without a position there is nothing the age could be the age of (the line above says so).
            if (m.position != null) lastUpdatedLabel(m.lastSeen?.toLocal(), now),
            if (m.batteryPercent > 0) 'Battery ${m.batteryPercent}%',
            if (m.showsCharging) 'Charging',
          ]);
    final Widget words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Semantics(
          header: true,
          child: Text(
            m.displayName,
            key: const Key('person_name'),
            style: AppType.title.copyWith(height: AppType.normalLine, color: c.text),
          ),
        ),
        _statusLine(context),
        MinuteBuilder(
          builder: (BuildContext _, DateTime now) {
            final String line = updated(widget.now ?? now);
            return line.isEmpty
                ? const SizedBox.shrink()
                : Text(line, key: const Key('person_last_updated'), style: meta);
          },
        ),
      ],
    );
    final bool large = largeText(context);
    final Widget? refresh = _isSelf
        ? null
        : DsPillButton.small(
            label: _requesting ? 'Asking…' : 'Refresh',
            padding: 15,
            semanticLabel: 'Ask ${m.name} to update their location',
            onPressed: _requesting ? null : _requestUpdate,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            StatusAvatar(member: m, size: 52, plain: true, fontSize: 20),
            const SizedBox(width: AppSpace.md),
            Expanded(child: words),
            if (refresh != null && !large) ...<Widget>[const SizedBox(width: AppSpace.md), refresh],
          ],
        ),
        // At large text the words need the whole line.
        if (refresh != null && large) ...<Widget>[const SizedBox(height: AppSpace.sm), refresh],
      ],
    );
  }

  Widget _statusLine(BuildContext context) {
    final Member m = widget.member;
    final DsColors c = DsColors.of(context);
    Widget line(double? mps, UnitSystem units) => Text(
          personSentence(m, speedMps: mps, units: units),
          key: const Key('person_status_line'),
          style: AppType.text.copyWith(height: AppType.normalLine, color: c.textSecondary),
        );
    if (m.movement != MovementType.car) {
      return line(null, UnitPreferenceService.units.value);
    }
    return LiveSpeedBuilder(
      member: m,
      builder: (BuildContext _, double? mps, UnitSystem u) => line(mps, u),
    );
  }

  // ---- actions ------------------------------------------------------------

  Widget _actions(BuildContext context) {
    final Member m = widget.member;
    final double? dist = _distanceM;
    final String? phone = m.phone;
    final List<Widget> tiles = <Widget>[
      if (!_isSelf && m.position != null)
        ValueListenableBuilder<UnitSystem>(
          valueListenable: UnitPreferenceService.units,
          builder: (BuildContext _, UnitSystem u, __) => _ActionTile(
            label: 'Directions',
            icon: OrbIcons.directions,
            primary: true,
            semanticLabel: dist == null
                ? 'Directions to ${m.name}'
                : '${m.name} is ${u.formatDistance(dist)} from you. Get directions',
            onTap: _directions,
          ),
        ),
      if (!_isSelf && phone != null)
        _ActionTile(
          label: 'Call',
          icon: OrbIcons.call,
          semanticLabel: 'Call ${m.name}',
          onTap: () => _launch(Uri(scheme: 'tel', path: phone), 'Could not open the dialer.'),
        ),
      if (!_isSelf && (widget.onMessage != null || phone != null))
        _ActionTile(
          label: 'Message',
          icon: OrbIcons.chat,
          semanticLabel: 'Message ${m.name}',
          onTap: widget.onMessage ??
              () => _launch(Uri(scheme: 'sms', path: phone), 'Could not open messages.'),
        ),
      _ActionTile(
        label: 'History',
        icon: OrbIcons.clock,
        semanticLabel: 'Daily history of ${m.name}',
        onTap: () => openDailyHistory(context, m),
      ),
    ];
    // One row of equal tiles; two per row at large text, where the words no longer fit.
    final bool large = largeText(context);
    final int perRow = large ? 2 : tiles.length;
    return Column(
      key: const Key('person_actions'),
      children: <Widget>[
        for (int i = 0; i < tiles.length; i += perRow) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpace.sm),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int k = i; k < i + perRow && k < tiles.length; k++) ...<Widget>[
                  if (k > i) const SizedBox(width: AppSpace.sm),
                  Expanded(child: tiles[k]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  void _directions() {
    final LatLng? p = widget.member.position;
    if (p == null) return;
    _launch(
      Uri.parse('geo:${p.latitude},${p.longitude}'
          '?q=${p.latitude},${p.longitude}(${Uri.encodeComponent(widget.member.name)})'),
      'No maps app found.',
    );
  }

  // ---- place alerts switch ------------------------------------------------

  Widget _alertsCard(BuildContext context) {
    final Member m = widget.member;
    final DsColors c = DsColors.of(context);
    final ValueChanged<bool>? change = (_alertsOn == null || _alertsBusy) ? null : _setAlerts;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: c.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 15),
        child: Row(
          children: <Widget>[
            Expanded(
              // The switch says the same words.
              child: ExcludeSemantics(
                excluding: !_alertsFailed,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Place alerts',
                      style: AppType.body.copyWith(fontSize: 14, height: AppType.normalLine, color: c.text),
                    ),
                    Text(
                      _alertsFailed
                          ? 'Could not load this setting. Open ${m.name} again to retry.'
                          : 'Tell me when ${m.name} arrives or leaves',
                      style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AppSpace.md),
            DsToggle(
              key: const Key('person_place_alerts_switch'),
              // Unknown reads as on (the default) but cannot be moved; a failed load is off and says so.
              value: _alertsOn ?? !_alertsFailed,
              semanticLabel: 'Place alerts. Tell me when ${m.name} arrives or leaves',
              onChanged: change,
            ),
          ],
        ),
      ),
    );
  }

  // ---- today --------------------------------------------------------------

  Widget _today(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final TextStyle plain = AppType.secondary.copyWith(height: AppType.normalLine, color: c.muted);
    Widget body;
    if (_dayLoading) {
      body = const Padding(
        padding: EdgeInsets.all(AppSpace.lg),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (isDayRefusal(_dayError)) {
      final Member m = widget.member;
      body = Padding(
        padding: const EdgeInsets.only(top: AppSpace.s10),
        child: Text(
          // Someone whose place is on the map does share it; only their day is kept back.
          m.position == null
              ? '${m.name} isn’t sharing with you right now.'
              : '${m.name}’s places and trips aren’t shared with you.',
          key: const Key('person_today_refused'),
          style: plain,
        ),
      );
    } else if (_dayError != null) {
      body = Padding(
        padding: const EdgeInsets.only(top: AppSpace.sm),
        child: MapStrip(message: 'Couldn’t load today.', actionLabel: 'Retry', onAction: _loadDay),
      );
    } else {
      final List<_Moment> moments = _moments();
      final Object? missing = _day?.tripsError ?? _day?.placesError;
      if (moments.isEmpty && missing != null) {
        body = const SizedBox.shrink();
      } else if (moments.isEmpty) {
        body = Padding(
          padding: const EdgeInsets.only(top: AppSpace.s10),
          child: Text('No places or trips yet today.', key: const Key('person_today_empty'), style: plain),
        );
      } else {
        body = ValueListenableBuilder<UnitSystem>(
          valueListenable: UnitPreferenceService.units,
          builder: (BuildContext context, UnitSystem u, __) {
            final double timeWidth = _widest(context, <String>[for (final _Moment x in moments) x.time], plain);
            return Column(
              children: <Widget>[
                for (final _Moment x in moments) _TodayRow(moment: x, units: u, timeWidth: timeWidth),
              ],
            );
          },
        );
      }
      if (missing != null) {
        final String missingWords =
            _day?.tripsError != null ? 'Couldn’t load today’s trips.' : 'Couldn’t load today’s places.';
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            body,
            const SizedBox(height: AppSpace.sm),
            if (isDayRefusal(missing))
              Text(missingWords, style: plain)
            else
              MapStrip(message: missingWords, actionLabel: 'Retry', onAction: _loadDay),
          ],
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          header: true,
          child: Text(
            'Today',
            style: AppType.body.copyWith(fontSize: 14, height: AppType.normalLine, color: c.text),
          ),
        ),
        const SizedBox(height: 1),
        body,
      ],
    );
  }

  /// Places and trips of the day as one line of events, newest first.
  List<_Moment> _moments() {
    final DateTime dayStart = DateTime(_now.year, _now.month, _now.day);
    final List<_Moment> out = <_Moment>[
      for (final HistoryVisit v in _day?.places ?? const <HistoryVisit>[])
        _Moment(
          at: v.arrivedAt.toLocal(),
          time: v.arrivedAt.toLocal().isAfter(dayStart) ? formatClock(v.arrivedAt.toLocal()) : 'overnight',
          title: (UnitSystem _) => v.placeName,
          detail: (UnitSystem _) => _stillThere(v) ? 'Still there' : 'Left at ${formatClock(v.departedAt.toLocal())}',
          kind: _stillThere(v) ? _MomentKind.here : _MomentKind.past,
          onTap: () => openDailyHistory(context, widget.member),
        ),
      for (final DayTrip d in _day?.trips ?? const <DayTrip>[])
        _Moment(
          at: d.trip.startedAt.toLocal(),
          time: formatClock(d.trip.startedAt.toLocal()),
          title: (UnitSystem u) => '${_tripWord(d.trip.mode)} · ${u.formatDistance(d.trip.distanceM)}',
          detail: (UnitSystem u) => <String>[
            formatTripDuration(d.trip.duration),
            if (d.trip.maxSpeedMps > 0) 'top speed ${u.formatSpeed(d.trip.maxSpeedMps)}',
          ].join(', '),
          extra: 'From ${d.fromName ?? 'the start'} to ${d.toName ?? 'the end'}',
          kind: _MomentKind.trip,
          onTap: () => _push(TripDetailScreen(trip: d.trip)),
        ),
    ]..sort((_Moment a, _Moment b) => b.at.compareTo(a.at));
    return out;
  }

  static String _tripWord(TripMode m) => switch (m) {
        TripMode.driving => 'Drive',
        TripMode.walking => 'Walk',
        TripMode.other => 'Trip',
      };

  /// Only the latest visit can still be going on.
  bool _stillThere(HistoryVisit v) =>
      identical(v, _day!.places.last) && v.departedAt.isAfter(_now.subtract(const Duration(minutes: 5)));

  /// The times start on one edge, right after the widest one is measured.
  static double _widest(BuildContext context, List<String> words, TextStyle style) {
    double w = 0;
    for (final String s in words) {
      final TextPainter p = TextPainter(
        text: TextSpan(text: s, style: style),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      if (p.width > w) w = p.width;
      p.dispose();
    }
    return w.ceilToDouble();
  }

  // ---- this week ----------------------------------------------------------

  Widget _weekCard(BuildContext context) {
    final WeeklyMember? w = _week;
    final DsColors c = DsColors.of(context);
    Widget row(String key, String label, IconData icon, int? cur, int? prev) =>
        _MetricRow(key: Key('person_metric_$key'), label: label, icon: icon, current: cur, previous: prev);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Semantics(
                header: true,
                child: Text('This week’s drives', style: AppType.label.copyWith(color: c.muted)),
              ),
            ),
            Text(weekSinceLabel(_now), style: AppType.helper.copyWith(color: c.muted)),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        DsRowGroup(
          nested: true,
          children: <Widget>[
            row('speeding', 'Speeding', OrbIcons.gauge, w?.current.speeding, w?.previous.speeding),
            row('distracted', 'Distracted', OrbIcons.devices, w?.current.phoneUse, w?.previous.phoneUse),
            row('accel', 'Rapid acceleration', OrbIcons.bolt, w?.current.rapidAccel, w?.previous.rapidAccel),
            row('braking', 'Hard braking', OrbIcons.octagonAlert, w?.current.hardBrake, w?.previous.hardBrake),
            ValueListenableBuilder<UnitSystem>(
              valueListenable: UnitPreferenceService.units,
              builder: (BuildContext _, UnitSystem u, __) => DsListRow(
                key: const Key('person_open_weekly'),
                title: 'Weekly drive report',
                subtitle: w != null && w.current.drives > 0
                    ? '${w.current.drives} ${w.current.drives == 1 ? 'drive' : 'drives'}'
                        ' · ${u.formatDistance(w.current.distanceM)}'
                    : null,
                leading: const DsIconTile(OrbIcons.chart),
                chevron: true,
                onTap: () => _push(WeeklySummaryScreen(api: widget.weekly, selfId: widget.selfId)),
              ),
            ),
          ],
        ),
        if (_weekFailed) ...<Widget>[
          const SizedBox(height: AppSpace.sm),
          MapStrip(message: 'Couldn’t load this week’s drives.', actionLabel: 'Retry', onAction: _loadWeek),
        ],
      ],
    );
  }

  // ---- the rest -----------------------------------------------------------

  Widget _more(BuildContext context) {
    final Member m = widget.member;
    final double? dist = _distanceM;
    return DsRowGroup(
      nested: true,
      children: <Widget>[
        if (dist != null)
          ValueListenableBuilder<UnitSystem>(
            valueListenable: UnitPreferenceService.units,
            builder: (BuildContext _, UnitSystem u, __) => DsListRow(
              key: const Key('person_distance'),
              title: 'Distance from you',
              leading: const DsIconTile(OrbIcons.route),
              value: u.formatDistance(dist),
            ),
          ),
        if (_alertsOn == true && !_isSelf)
          DsListRow(
            key: const Key('person_customize_places'),
            title: 'Place alerts by place',
            leading: const DsIconTile(OrbIcons.bell),
            chevron: true,
            onTap: () => _push(PlaceAlertRulesScreen(memberId: m.id, memberName: m.name)),
          ),
        DsListRow(
          key: const Key('person_open_trips'),
          title: 'Trips',
          leading: const DsIconTile(OrbIcons.car),
          chevron: true,
          onTap: () => _push(TripsScreen(member: m)),
        ),
        DsListRow(
          key: const Key('person_open_profile'),
          title: 'Profile and settings',
          leading: const DsIconTile(OrbIcons.person),
          chevron: true,
          onTap: () => _push(MemberProfileScreen(member: m, selfUserId: widget.selfId)),
        ),
      ],
    );
  }
}

/// One of the equal tiles under the name: icon over a 12 dp word, 64 dp tall.
class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.label,
    required this.icon,
    required this.onTap,
    this.primary = false,
    this.semanticLabel,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool primary;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Color ink = primary ? c.onAccent : c.text;
    final BorderRadius corners = BorderRadius.circular(AppRadius.button);
    return Semantics(
      button: true,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: primary ? c.accent : c.raised,
        shape: RoundedRectangleBorder(
          borderRadius: corners,
          side: primary ? BorderSide.none : BorderSide(color: c.borderStrong),
        ),
        child: InkWell(
          borderRadius: corners,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: AppSpace.sm),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(icon, size: 20, color: ink),
                  const SizedBox(height: 6),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.helper.copyWith(
                      height: AppType.normalLine,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({
    super.key,
    required this.label,
    required this.icon,
    required this.current,
    required this.previous,
  });

  final String label;
  final IconData icon;

  /// Null when the metric is not tracked (e.g. phone use not opted in).
  final int? current;
  final int? previous;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final int? n = current;
    final int p = previous ?? 0;
    // More risky events than last week is worse (red up); fewer is better.
    final (IconData arrow, Color arrowColor, String trend) = n == null || n == p
        ? (OrbIcons.minus, c.muted, 'same as last week')
        : n > p
            ? (OrbIcons.arrowUp, c.dangerAccent, 'up from last week')
            : (OrbIcons.arrowDown, c.success, 'down from last week');
    return Semantics(
      label: '$label ${n ?? 'not tracked'}, $trend',
      excludeSemantics: true,
      child: DsListRow(
        title: label,
        leading: DsIconTile(icon),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              n?.toString() ?? '–',
              key: const Key('metric_count'),
              style: AppType.body.copyWith(color: n == null ? c.muted : c.text),
            ),
            const SizedBox(width: AppSpace.sm),
            Icon(arrow, size: 16, color: arrowColor),
          ],
        ),
      ),
    );
  }
}

enum _MomentKind { here, trip, past }

/// One line of "Today".
class _Moment {
  const _Moment({
    required this.at,
    required this.time,
    required this.title,
    required this.detail,
    required this.kind,
    required this.onTap,
    this.extra,
  });

  final DateTime at;
  final String time;
  final String Function(UnitSystem u) title;
  final String Function(UnitSystem u) detail;

  /// Said by screen readers only.
  final String? extra;
  final _MomentKind kind;
  final VoidCallback onTap;
}

class _TodayRow extends StatelessWidget {
  const _TodayRow({required this.moment, required this.units, required this.timeWidth});

  final _Moment moment;
  final UnitSystem units;
  final double timeWidth;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final _Moment m = moment;
    final TextStyle plain = AppType.secondary.copyWith(height: AppType.normalLine, color: c.muted);
    final bool trip = m.kind == _MomentKind.trip;
    return Semantics(
      button: true,
      label: '${m.time}: ${m.title(units)}. ${m.detail(units)}${m.extra == null ? '' : '. ${m.extra}'}',
      excludeSemantics: true,
      onTap: m.onTap,
      child: InkWell(
        onTap: m.onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                  decoration: BoxDecoration(
                    color: switch (m.kind) {
                      _MomentKind.here => c.accentInk,
                      _MomentKind.trip => c.infoAccent,
                      _MomentKind.past => c.faint,
                    },
                    borderRadius: BorderRadius.circular(trip ? 3 : AppRadius.pill),
                  ),
                ),
                const SizedBox(width: AppSpace.s10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(m.title(units), style: plain.copyWith(fontWeight: FontWeight.w600, color: c.text)),
                      Text(m.detail(units), style: plain),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.s10),
                SizedBox(width: timeWidth, child: Text(m.time, style: plain)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
