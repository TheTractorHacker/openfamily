import '../widgets/attention_center.dart';
import '../utils/self_label.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../models/member.dart';
import '../models/trip.dart';
import '../models/trip_report.dart';
import '../services/attention_service.dart';
import '../services/circle_selection.dart' show kAllCircles;
import '../services/driving/driving_settings.dart';
import '../services/driving_presence.dart';
import '../services/speed_units.dart';
import '../services/trip_report_service.dart';
import '../services/trips_service.dart';
import '../theme/app_theme.dart';
import '../services/e2ee/private_runtime.dart';
import '../services/processing/primary_lanes.dart';
import '../services/processing/phone_report_merge.dart';
import '../services/processing/processing_source.dart';
import '../services/offline/offline_cache.dart' show Cached;
import '../widgets/phone_driving_widgets.dart';
import '../widgets/processing_widgets.dart';
import '../widgets/drive_kit.dart';
import '../widgets/driving_event_chips.dart';
import '../widgets/driving_event_sheet.dart';
import '../widgets/driving_page_widgets.dart';
import '../widgets/driving_report_cards.dart';
import '../widgets/ds/ds.dart';
import 'driving_detection_screen.dart';
import 'inbox_screen.dart';
import 'my_processing_screen.dart';
import 'trip_detail_screen.dart';
import 'trips_screen.dart';
import 'weekly_summary_screen.dart';

/// The Driving tab: who is driving now, the period's totals, a per-day chart,
/// the latest drives and one card per member. Everything comes from one
/// `GET /trips/report` request plus the live member snapshot.
class FamilyDrivingReportScreen extends StatefulWidget {
  const FamilyDrivingReportScreen({
    super.key,
    required this.members,
    required this.userId,
    this.circleId,
    this.api,
    this.tripsApi,
    this.clock,
    this.datePicker,
    this.sharing,
    this.detectionLoader,
    this.optInSync,
    this.lanes,
  });

  final ValueListenable<List<Member>> members;
  final ValueListenable<String?> userId;

  /// The circle selected on the map (null = unscoped, 'all' = every circle).
  final ValueListenable<String?>? circleId;
  final TripReportApi? api;

  /// Passed on to [TripsScreen] and [TripDetailScreen].
  final TripsApi? tripsApi;

  /// Overridable "now" (tests).
  final DateTime Function()? clock;

  /// Overridable picker (tests); returns any day in the chosen period.
  final Future<DateTime?> Function(BuildContext, DateTime now)? datePicker;

  /// This phone's location sharing (false = paused). Null means unknown/on.
  final ValueListenable<bool>? sharing;

  /// Whether Driving detection is on. Defaults to the stored preference
  /// (missing = on).
  final Future<bool> Function()? detectionLoader;

  /// Tells the server the effective detection opt-in (the app passes
  /// `DrivingEventsService.syncOptIn`). Null = do nothing (tests).
  final Future<bool> Function()? optInSync;

  /// Injected in tests; defaults to the running app's processing lanes.
  final PrimaryLanesLoader? lanes;

  @override
  State<FamilyDrivingReportScreen> createState() => _State();
}

class _State extends State<FamilyDrivingReportScreen> {
  late final TripReportApi _api = widget.api ?? TripReportService.instance;

  String _period = 'week';
  late DateTime _anchor = periodStartOf(_period, _now);
  DateTime? _day;
  TripReport? _report;
  TripsException? _error;
  bool _loading = true;
  bool? _detectionOn;
  bool _disclosureSeen = true;
  int _seq = 0;

  /// When the shown report was saved, if the server could not be reached and
  /// the last saved copy is shown instead.
  DateTime? _cachedAt;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    UnitPreferenceService.ensureLoaded();
    widget.circleId?.addListener(_reload);
    PrivateRuntime.primaryPrivate.addListener(_onPrivateChanged);
    widget.optInSync?.call();
    _loadPrefs();
    if (_lanesMode) {
      _loadLanes();
    } else {
      _load();
    }
  }

  // The app learns that the primary circle is Private a moment after start:
  // the tab may already be open. Load the processing lanes then (never leave
  // the "could not load" card up), and go back to the plain report when the
  // circle turns Normal.
  void _onPrivateChanged() {
    if (!mounted) return;
    if (PrivateRuntime.primaryPrivate.value) {
      if (_lanes == null && !_lanesLoading) _loadLanes();
    } else {
      _laneSeq++; // a lanes load still running no longer applies
      _lanesLoading = false;
      _scopeNormal = false;
      _load();
    }
  }

  void _reload() {
    // Another circle was picked: nothing of the old one stays on screen, and whether it is a Private one is decided
    // again. Answers still on their way are dropped.
    _laneSeq++;
    _seq++;
    setState(() {
      _scopeNormal = false;
      _lanes = null;
      _lanesLoading = false;
      _report = null;
      _error = null;
      _cachedAt = null;
      _loading = true;
    });
    if (PrivateRuntime.primaryPrivate.value) {
      _loadLanes();
    } else {
      _load();
    }
  }

  /// True when the selected circle is a normal (not Private) one while the primary circle is Private: the plain
  /// server report is the right view then, not the processing lanes of a circle that is not selected.
  bool _scopeNormal = false;

  bool get _lanesMode => PrivateRuntime.primaryPrivate.value && !_scopeNormal;

  // Private circle with processing lanes: who computes whose figures.
  PrimaryLanes? _lanes;
  bool _lanesLoading = false;
  int _laneSeq = 0;

  bool get _hasServerMembers => _lanes?.members.any((MemberProcessing m) => m.origin == ProcessingOrigin.server) ?? false;

  bool get _private => _lanesMode && _lanes != null;

  /// People whose phone worked out their figures, with a name for each.
  List<MemberProcessing> get _phoneMembers =>
      _lanes?.members.where((MemberProcessing m) => m.origin == ProcessingOrigin.phone).toList() ?? const <MemberProcessing>[];

  /// What the dashboard shows. Normal circle: the server's report. Private
  /// circle: the server's report for the members whose lane is "server" plus
  /// the figures the phone-only members shared, in one set of totals, events,
  /// day chart and drive list.
  TripReport? get _viewReport {
    if (!_private) return _report;
    final PrimaryLanes l = _lanes!;
    final Set<String> phoneIds = <String>{for (final MemberProcessing m in _phoneMembers) m.userId};
    TripReport? base = _report;
    if (base != null) {
      base = base.withMembers(<MemberReport>[for (final MemberReport m in base.members) if (!phoneIds.contains(m.userId)) m]);
    } else if (!_hasServerMembers) {
      base = emptyReportFor(_period, _anchor, now: _now);
    }
    if (base == null) return null;
    return mergePhoneMembers(base, <PhoneReportMember>[
      for (final MemberProcessing m in _phoneMembers) PhoneReportMember(userId: m.userId, name: l.nameOf(m.userId), processing: m),
    ]);
  }

  Future<void> _loadLanes() async {
    if (!mounted) return;
    final int seq = ++_laneSeq;
    final String? scope = _scope;
    setState(() => _lanesLoading = true);
    PrimaryLanes? l;
    try {
      l = await (widget.lanes ?? () => loadPrimaryLanes(circleId: scope))();
    } catch (_) {}
    if (!mounted || seq != _laneSeq) return;
    bool normal = false;
    if (l == null) {
      // No lanes for this circle. If it is simply not a Private circle, show the plain server report for it.
      try {
        normal = scope != null && await PrivateRuntime.instance.privateTargetFor(scope) == null;
      } catch (_) {}
      if (!mounted || seq != _laneSeq) return;
    }
    setState(() {
      _scopeNormal = normal;
      _lanes = normal ? null : (l ?? _lanes); // offline: keep the last verified view
      _lanesLoading = false;
    });
    await _load();
  }

  @override
  void dispose() {
    widget.circleId?.removeListener(_reload);
    PrivateRuntime.primaryPrivate.removeListener(_onPrivateChanged);
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final bool on = await (widget.detectionLoader?.call() ??
        DrivingSettings.sensorEnabled(reload: false));
    final bool seen = await DrivingSettings.disclosureSeen();
    if (!mounted) return;
    setState(() {
      _detectionOn = on;
      _disclosureSeen = seen;
    });
  }

  String? get _scope {
    final String? id = widget.circleId?.value;
    return id == null || id == kAllCircles ? null : id;
  }

  Future<void> _load() async {
    if (_lanesMode) {
      if (_lanes == null) return; // the lanes decide who the server can speak for
      if (!_hasServerMembers) {
        // Nobody here uses the server: the dashboard is built from the phones' own figures.
        setState(() {
          _report = null;
          _error = null;
          _cachedAt = null;
          _loading = false;
        });
        return;
      }
    }
    final int seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Object a = _api;
      final Cached<TripReport> r = a is CachedTripReportApi
          ? await a.reportCached(start: _anchor, period: _period, circleId: _scope)
          : Cached<TripReport>(await _api.report(start: _anchor, period: _period, circleId: _scope));
      if (!mounted || seq != _seq) return;
      setState(() {
        _report = r.value;
        _cachedAt = r.fromCache ? (r.savedAt ?? _now) : null;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = mapTripsError(e);
        _loading = false;
      });
    }
  }

  void _goTo(String period, DateTime anchor) {
    final DateTime cur = periodStartOf(period, _now);
    setState(() {
      _period = period;
      _anchor = anchor.isAfter(cur) ? cur : periodStartOf(period, anchor);
      _day = null;
      _report = null;
    });
    _load();
  }

  bool get _canNext =>
      !shiftPeriod(_period, _anchor, 1).isAfter(periodStartOf(_period, _now));

  Future<void> _pickDate() async {
    final DateTime now = _now;
    final DateTime? d = await (widget.datePicker?.call(context, now) ??
        showDatePicker(
          context: context,
          initialDate: _anchor,
          firstDate: DateTime(now.year - 2),
          lastDate: now,
          helpText: _period == 'month'
              ? 'Pick any day in the month'
              : 'Pick any day in the week',
        ));
    if (d == null || !mounted) return;
    _goTo(_period, d);
  }

  Future<void> _openDetection() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const DrivingDetectionScreen()),
    );
    await _loadPrefs();
  }

  Future<void> _dismissDisclosure({bool openSettings = false}) async {
    setState(() => _disclosureSeen = true);
    await DrivingSettings.markDisclosureSeen();
    if (openSettings && mounted) await _openDetection();
  }

  // ---- members ----

  Member _memberFor(String id, String name) {
    // The shared roster does not mark this phone's own user, and the avatar needs it for its colour.
    final bool self = id == widget.userId.value;
    for (final Member m in widget.members.value) {
      if (m.id == id) return self && !m.isSelf ? m.copyWith(isSelf: true) : m;
    }
    return Member(
      id: id,
      name: name,
      position: null,
      status: MemberStatus.normal,
      batteryPercent: 0,
      address: '',
      isSelf: self,
    );
  }

  String _nameOf(MemberReport m) =>
      m.userId == widget.userId.value ? selfLabel(m.name) : (m.name.isEmpty ? 'Member' : m.name);

  void _openMember(Member m) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TripsScreen(member: m, api: widget.tripsApi),
      ),
    );
  }

  void _openTrip(RecentTrip t) {
    if (t.onDevice) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(
              '${t.userId == widget.userId.value ? 'This drive was' : '${t.name.isEmpty ? 'This person' : t.name}\'s drive was'} '
              'worked out on their own phone, so the route map stays there.'),
        ));
      return;
    }
    final Trip trip = Trip(
      id: t.id,
      userId: t.userId,
      startedAt: t.startedAt,
      endedAt: t.endedAt,
      durationS: t.durationS,
      distanceM: t.distanceM,
      maxSpeedMps: t.maxSpeedMps,
      avgSpeedMps: t.durationS > 0 ? t.distanceM / t.durationS : 0,
      mode: TripMode.driving,
      speedSource: 'device_gps',
      start: const LatLng(0, 0),
      end: const LatLng(0, 0),
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TripDetailScreen(trip: trip, api: widget.tripsApi),
      ),
    );
  }

  // ---- build ----

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: PrivateRuntime.primaryPrivate,
        builder: (BuildContext context, bool isPrivate, _) {
          if (!isPrivate || _scopeNormal) return _buildScreen(context);
          if (_lanesLoading && _lanes == null) {
            return const DsScreen(title: 'Driving', root: true, children: <Widget>[DsSkeletonList(rows: 4)]);
          }
          if (_lanes == null) {
            // Never a dead end: the lanes could not be read just now (offline, keys still loading). Say so and retry.
            return DsScreen(
              title: 'Driving',
              root: true,
              children: <Widget>[
                QuietEmpty(
                  key: const Key('driving-lanes-failed'),
                  icon: OrbIcons.cloudOff,
                  title: 'Could not load the driving report',
                  message: 'Try again in a moment. Your data is not affected.',
                  action: DsPillButton(label: 'Try again', icon: OrbIcons.refresh, onPressed: _loadLanes),
                ),
              ],
            );
          }
          return _buildScreen(context);
        },
      );

  Widget _buildScreen(BuildContext context) {
    // The mockups space the page of notices a little wider than the page of figures.
    final bool empty = _viewReport?.isEmpty ?? false;
    final double gap = empty ? AppSpace.s10 : AppSpace.sm;
    return ValueListenableBuilder<UnitSystem>(
      valueListenable: UnitPreferenceService.units,
      builder: (BuildContext context, UnitSystem units, _) => DsScreen(
        title: 'Driving',
        root: true,
        gap: gap,
        topGap: gap,
        bottomPadding: AppSpace.lg,
        onRefresh: () => _lanesMode ? _loadLanes() : _load(),
        header: ValueListenableBuilder<List<AttentionItem>>(
          valueListenable: AttentionService.instance,
          builder: (BuildContext context, List<AttentionItem> items, _) => DrivingHeader(
          period: _period,
          onPeriod: (String p) {
            if (p != _period) _goTo(p, _anchor);
          },
          trailing: <Widget>[
            if (items.isNotEmpty) const AttentionButton(),
            DsIconButton(
              key: const ValueKey<String>('driving-inbox'),
              tooltip: 'Inbox',
              icon: OrbIcons.mail,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const InboxScreen()),
              ),
            ),
          ],
        )),
        children: <Widget>[
          if (!_disclosureSeen && _detectionOn == true)
            DrivingNoticeCard(
              icon: OrbIcons.shield,
              title: 'Driving detection is on',
              message: 'Your phone reads its motion sensor only while '
                  'you are driving, to notice hard braking and '
                  'sudden acceleration. Only the detected events '
                  'are uploaded, never the raw sensor data. You '
                  'can turn it off at any time.',
              actionLabel: 'Okay',
              onAction: _dismissDisclosure,
              secondaryLabel: 'Change in Settings',
              onSecondary: () => _dismissDisclosure(openSettings: true),
            ),
          ValueListenableBuilder<List<Member>>(
            valueListenable: widget.members,
            builder: (BuildContext context, List<Member> all, _) {
              final List<Member> driving = <Member>[
                ...all.where((Member m) => m.drivingView().isDriving && m.id == widget.userId.value),
                ...all.where((Member m) => m.drivingView().isDriving && m.id != widget.userId.value),
              ];
              if (driving.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: EdgeInsets.only(bottom: gap),
                child: DrivingNowStrip(
                  driving: driving,
                  selfId: widget.userId.value,
                  units: units,
                  onTap: _openMember,
                ),
              );
            },
          ),
          const DsGap(0),
          DrivingPeriodBar(
            period: _period,
            title: periodTitle(_period, _anchor, now: _now),
            caption: _caption(),
            canNext: _canNext,
            gap: gap,
            onPrev: () => _goTo(_period, shiftPeriod(_period, _anchor, -1)),
            onNext: () => _goTo(_period, shiftPeriod(_period, _anchor, 1)),
            onThis: () => _goTo(_period, _now),
            onLast: () => _goTo(
              _period,
              shiftPeriod(_period, periodStartOf(_period, _now), -1),
            ),
            onPick: _pickDate,
          ),
          ..._content(context, units),
        ],
      ),
    );
  }

  /// The way to "this week against last week", on every state of the page.
  Widget _weeklyLink() => PlainRows(
        children: <Widget>[
          PlainRow(
            key: const ValueKey<String>('weekly-summary-link'),
            icon: OrbIcons.chart,
            title: 'Weekly summary',
            subtitle: 'This week against last week',
            chevron: true,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => WeeklySummaryScreen(selfId: widget.userId.value, members: widget.members.value),
              ),
            ),
          ),
        ],
      );

  Widget _phoneCard(MemberProcessing mp, String name, bool mine, UnitSystem units) {
    void openMine() => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => const MyProcessingScreen()));
    return PhoneDrivingCard(
      name: name,
      member: mp,
      from: _anchor,
      to: periodEndOf(_period, _anchor),
      units: units,
      now: _now,
      onUseServer: mine ? openMine : null,
      onComputeOnPhone: mine ? openMine : null,
      onTap: () => _openMember(_memberFor(mp.userId, _lanes?.nameOf(mp.userId) ?? name)),
    );
  }

  String? _caption() {
    final String unit = _period == 'month' ? 'month' : 'week';
    final DateTime cur = periodStartOf(_period, _now);
    if (_anchor == cur) return 'This $unit';
    if (_anchor == shiftPeriod(_period, cur, -1)) return 'Last $unit';
    return null;
  }

  List<Widget> _content(BuildContext context, UnitSystem units) {
    final TripReport? r = _viewReport;
    if (r == null) {
      if (_loading) return const <Widget>[DrivingReportSkeleton()];
      final TripsException e = _error ?? const TripsException(TripsFailure.other, 'Please try again in a moment.');
      return <Widget>[
        if (e.kind == TripsFailure.offline)
          DsErrorState(
            icon: OrbIcons.cloudOff,
            title: 'You are offline',
            message:
                'The driving report needs a connection to the server. '
                'Pull down or try again once you are back online.',
            onRetry: _reload,
          )
        else
          DsErrorState(
            title: 'Could not load the report',
            message: e.message,
            onRetry: _load,
          ),
        // People who keep their data on their phone do not need the server.
        if (_private)
          for (final MemberProcessing mp in _phoneMembers)
            _phoneCard(mp, mp.userId == widget.userId.value ? 'You' : _lanes!.nameOf(mp.userId), mp.userId == widget.userId.value, units),
        _weeklyLink(),
      ];
    }
    final String phrase = periodPhraseFor(_period, _anchor, _now);
    final String? me = widget.userId.value;
    final List<MemberReport> sorted = <MemberReport>[
      ...r.members.where((MemberReport m) => m.userId == me),
      ...r.members.where((MemberReport m) => m.userId != me),
    ];
    final List<MemberReport> active =
        sorted.where((MemberReport m) => m.drives > 0).toList();
    final List<MemberReport> idle =
        sorted.where((MemberReport m) => m.drives == 0).toList();
    final String? topId = r.totals.topSpeedUserId;
    MemberReport? topM;
    for (final MemberReport m in r.members) {
      if (m.userId == topId) topM = m;
    }
    final bool noPhone = r.totals.events.phoneUse == null;
    final bool sharingPaused = widget.sharing?.value == false;
    final bool priv = _private;
    final bool anyPhoneFigures = priv &&
        _phoneMembers.any((MemberProcessing m) => m.placeholder == null && r.members.any((MemberReport x) => x.userId == m.userId));
    Widget card(MemberReport m) {
      final MemberProcessing? mp = priv ? _lanes!.memberById(m.userId) : null;
      if (mp != null && mp.origin == ProcessingOrigin.phone) {
        return _phoneCard(mp, _nameOf(m), m.userId == me, units);
      }
      final Widget c = MemberDrivingCard(
        report: m,
        member: _memberFor(m.userId, m.name),
        displayName: _nameOf(m),
        units: units,
        onTap: () => _openMember(_memberFor(m.userId, m.name)),
      );
      if (!priv) return c;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        const Padding(padding: EdgeInsets.only(bottom: AppSpace.xs), child: LaneChip(server: true)),
        c,
      ]);
    }

    // Phone-only members whose phone has not shared anything yet.
    final List<Widget> waiting = <Widget>[
      if (priv)
        for (final MemberProcessing mp in _phoneMembers)
          if (mp.placeholder != null)
            _phoneCard(mp, mp.userId == me ? 'You' : _lanes!.nameOf(mp.userId), mp.userId == me, units),
    ];

    final List<RecentTrip> shown = _day == null
        ? r.recentTrips
        : r.recentTrips
              .where((RecentTrip t) =>
                  DateTime(t.startedAt.year, t.startedAt.month, t.startedAt.day) ==
                  _day)
              .toList();
    ReportDay? dayInfo;
    for (final ReportDay d in r.days) {
      if (d.date == _day) dayInfo = d;
    }

    return <Widget>[
      if (_error != null || _cachedAt != null)
        RetryStrip(
          key: const Key('driving-offline-banner'),
          message: _cachedAt != null
              ? 'You are offline. Showing the report saved ${sinceText(_cachedAt!, _now)}.'
              : (_error!.kind == TripsFailure.offline
                  ? 'You are offline. Showing the last report.'
                  : 'Could not refresh. Showing the last report.'),
          onRetry: _reload,
        ),
      if (_loading) const LinearProgressIndicator(minHeight: 4),
      if (sharingPaused)
        const DrivingNoticeCard(
          icon: OrbIcons.pauseCircle,
          warning: true,
          title: 'Your location sharing is paused',
          message: 'Drives are not recorded for you while sharing is paused. '
              'Turn sharing back on from the Map tab.',
        ),
      if (_detectionOn == false)
        DrivingNoticeCard(
          icon: OrbIcons.phone,
          warning: true,
          title: 'Hard braking and phone use need Driving detection',
          message: 'Driving detection is turned off on this phone, so braking '
              'and acceleration are only estimated from GPS.',
          actionLabel: 'Open Driving detection',
          onAction: _openDetection,
        ),
      if (r.isEmpty) ...<Widget>[
        QuietEmpty(
          icon: OrbIcons.car,
          title: 'No drives yet $phrase'.replaceAll('yet in this', 'in this'),
          message: 'Drives appear automatically when someone is moving faster '
              'than walking.',
        ),
        ...waiting,
        if (idle.isNotEmpty)
          NoDrivesGroup(
            names: idle.map(_nameOf).toList(),
            members: <Member>[for (final MemberReport m in idle) _memberFor(m.userId, m.name)],
            children: idle.map(card).toList(),
          ),
        _weeklyLink(),
      ] else ...<Widget>[
        DrivingEventChips(
          report: r,
          phrase: phrase,
          onTap: (DrivingEventKind k) => showDrivingEventSheet(
            context,
            report: r,
            kind: k,
            units: units,
            phrase: phrase,
            nameOf: _nameOf,
            memberOf: (MemberReport m) => _memberFor(m.userId, m.name),
          ),
        ),
        if (noPhone)
          LinkSentence(
            before: 'Phone use is off, so it shows Off rather than a zero. Turn it on in ',
            link: 'Driving detection',
            after: '.',
            onTap: _openDetection,
          ),
        DrivingSummaryCards(
          report: r,
          units: units,
          topSpeedMember: topM == null ? null : _memberFor(topM.userId, topM.name),
        ),
        _weeklyLink(),
        DsSectionHeader(sorted.length == 1 ? 'Driver' : 'Drivers'),
        for (final MemberReport m in active) card(m),
        ...waiting,
        if (idle.isNotEmpty)
          NoDrivesGroup(
            names: idle.map(_nameOf).toList(),
            members: <Member>[for (final MemberReport m in idle) _memberFor(m.userId, m.name)],
            children: idle.map(card).toList(),
          ),
        if (r.days.isNotEmpty)
          DrivingDaysChart(
            days: r.days,
            units: units,
            today: _now,
            selected: _day,
            onSelect: (DateTime? d) => setState(() => _day = d),
          ),
        if (r.recentTrips.isNotEmpty) ...<Widget>[
          DsSectionHeader(_day == null ? 'Recent drives' : 'Drives on ${dayText(_day!)}'),
          if (_day != null)
            Align(
              alignment: Alignment.centerLeft,
              child: DsPillButton.small(label: 'Show all drives', onPressed: () => setState(() => _day = null)),
            ),
          if (shown.isEmpty)
            DrivingHint(
              dayInfo != null && dayInfo.drives > 0
                  ? 'This day is older than the latest ${r.recentTrips.length} '
                      'drives listed here. Open a driver above for every trip.'
                  : 'No drives on this day.',
            ),
          for (final RecentTrip t in shown)
            RecentDriveTile(
              trip: t,
              member: _memberFor(t.userId, t.name),
              name: t.userId == me ? selfLabel(t.name) : (t.name.isEmpty ? 'Member' : t.name),
              units: units,
              now: _now,
              onTap: () => _openTrip(t),
            ),
        ],
        if (anyPhoneFigures)
          const ProcessingNote(
            noteKey: Key('driving-private-note'),
            icon: OrbIcons.infoDot,
            text: 'People who keep their data on their phone are counted from the figures their phone shares. '
                'Place names and route maps for those drives stay on their phone.',
          ),
        if (r.gpsOnly)
          const DrivingHint(
            'Braking and acceleration here are estimated from GPS, which '
            'can miss short events. Speeds are GPS speed.',
          )
        else if (r.estimated)
          const DrivingHint('Speeds, braking and acceleration are GPS estimates.'),
      ],
    ];
  }
}
