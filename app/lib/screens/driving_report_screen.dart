import 'package:flutter/material.dart';
import 'encryption_keys_screen.dart';

import '../models/member.dart';
import '../models/trip.dart';
import '../services/circle_selection.dart';
import '../services/speed_units.dart';
import '../services/trips_service.dart';
import '../theme/app_theme.dart';
import '../services/e2ee/private_runtime.dart';
import '../services/processing/primary_lanes.dart';
import '../services/processing/processing_source.dart';
import '../widgets/phone_driving_widgets.dart';
import '../widgets/private_circle_widgets.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';
import '../widgets/trip_widgets.dart';

const List<String> kReportPeriods = <String>['day', 'week', 'month'];

/// Day / week / month driving report for a member. The speed-event threshold
/// is a local preference sent with each request; it is never stored on the
/// server and no alerts are raised.
class DrivingReportScreen extends StatefulWidget {
  const DrivingReportScreen({super.key, required this.member, this.api, this.lanes, this.clock});

  final Member member;

  /// Injected in tests; defaults to the running app's processing lanes.
  final PrimaryLanesLoader? lanes;
  final DateTime Function()? clock;
  final TripsApi? api;

  @override
  State<DrivingReportScreen> createState() => _DrivingReportScreenState();
}

class _DrivingReportScreenState extends State<DrivingReportScreen> {
  double _thresholdMps = UnitPreferenceService.defaultThresholdMps;
  // Value shown on the slider while dragging (display units).
  double? _dragValue;

  @override
  void initState() {
    super.initState();
    UnitPreferenceService.ensureLoaded();
    if (PrivateRuntime.primaryPrivate.value) _loadLanes();
    UnitPreferenceService.loadThreshold().then((double v) {
      if (mounted) setState(() => _thresholdMps = v);
    });
  }

  // Private circle with processing lanes: where this member's figures come from.
  MemberProcessing? _proc;
  String _procName = '';
  bool _lanesLoading = false;

  /// Not a Private circle's member: the plain server screen.
  bool _serverView = false;

  Future<void> _loadLanes() async {
    setState(() => _lanesLoading = true);
    final ({PrimaryLanes? lanes, bool serverView}) r =
        await loadMemberLanes(widget.member.id, circleId: CircleSelection.activeScope, loader: widget.lanes);
    final PrimaryLanes? l = r.lanes;
    if (!mounted) return;
    setState(() {
      _serverView = r.serverView;
      _proc = l?.memberById(widget.member.id);
      _procName = l?.nameOf(widget.member.id) ?? widget.member.name;
      _lanesLoading = false;
    });
  }

  void _commit(UnitSystem u, double displayValue) {
    final double mps = u.mpsFromSpeed(displayValue);
    setState(() {
      _thresholdMps = mps;
      _dragValue = null;
    });
    UnitPreferenceService.saveThreshold(mps);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: PrivateRuntime.primaryPrivate,
        builder: (BuildContext context, bool isPrivate, _) {
          if (!isPrivate) return _buildScreen(context);
          if (_lanesLoading) {
            return DsScreen(title: '${widget.member.name}\'s driving', backSize: 46, body: const Center(child: CircularProgressIndicator()));
          }
          if (_serverView) return _buildScreen(context);
          final MemberProcessing? p = _proc;
          if (p == null) {
            return DsScreen(
              title: 'Driving report',
              backSize: 46,
              body: LanesUnavailable(
                  title: 'Could not load the driving report',
                  detail: 'This phone could not read the circle\'s encrypted data. Check Encryption keys (use Repair encryption if it asks), then try again.',
                  onRetry: _loadLanes,
                  actionLabel: 'Encryption keys',
                  onAction: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EncryptionKeysScreen())),
                ),
            );
          }
          if (p.origin == ProcessingOrigin.server) return _buildScreen(context);
          return _buildPhoneOnly(context, p);
        },
      );

  /// Day / week / month figures a phone-only member's phone computed and shared.
  Widget _buildPhoneOnly(BuildContext context, MemberProcessing p) {
    final String name = _procName.isEmpty ? widget.member.name : _procName;
    final DateTime now = widget.clock?.call() ?? DateTime.now();
    return ValueListenableBuilder<UnitSystem>(
      valueListenable: UnitPreferenceService.units,
      builder: (BuildContext context, UnitSystem units, _) => DsScreen(
        title: '$name\'s driving',
        backSize: 46,
        listKey: const Key('driving-phone-only'),
        children: <Widget>[
          _periods(),
          PhoneDrivingCard(
            name: name,
            member: p,
            from: periodStartForKind(_period, now),
            to: periodEndOf(_period, periodStartForKind(_period, now)),
            units: units,
            now: now,
          ),
        ],
      ),
    );
  }

  /// The chosen period, and those opened before (they keep what they loaded).
  String _period = kReportPeriods.first;
  final Set<String> _opened = <String>{kReportPeriods.first};
  final Map<String, GlobalKey<_ReportPeriodViewState>> _views = <String, GlobalKey<_ReportPeriodViewState>>{
    for (final String p in kReportPeriods) p: GlobalKey<_ReportPeriodViewState>(),
  };

  Widget _periods() => DsSegmented<String>(
        options: const <String, String>{'day': 'Day', 'week': 'Week', 'month': 'Month'},
        selected: _period,
        onChanged: (String p) => setState(() {
          _period = p;
          _opened.add(p);
        }),
      );

  Widget _buildScreen(BuildContext context) => ValueListenableBuilder<UnitSystem>(
        valueListenable: UnitPreferenceService.units,
        builder: (BuildContext context, UnitSystem units, _) => DsScreen(
          title: '${widget.member.name}\'s driving',
          backSize: 46,
          onRefresh: () async => _views[_period]?.currentState?.refresh(),
          children: <Widget>[
            _periods(),
            _ThresholdControl(
              units: units,
              thresholdMps: _thresholdMps,
              dragValue: _dragValue,
              onChanged: (double v) => setState(() => _dragValue = v),
              onChangeEnd: (double v) => _commit(units, v),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (final String p in kReportPeriods)
                  if (_opened.contains(p))
                    Offstage(
                      offstage: p != _period,
                      child: ReportPeriodView(
                        key: _views[p],
                        member: widget.member,
                        period: p,
                        thresholdMps: _thresholdMps,
                        units: units,
                        api: widget.api ?? TripsService.instance,
                      ),
                    ),
              ],
            ),
          ],
        ),
      );
}

class _ThresholdControl extends StatelessWidget {
  const _ThresholdControl({
    required this.units,
    required this.thresholdMps,
    required this.dragValue,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final UnitSystem units;
  final double thresholdMps;
  final double? dragValue;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool imperial = units == UnitSystem.imperial;
    final double min = imperial ? 30 : 50;
    final double max = imperial ? 100 : 160;
    final double current =
        (dragValue ?? units.speedFromMps(thresholdMps)).clamp(min, max);
    final String shown = '${current.round()} ${units.speedLabel}';
    return DsCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ExcludeSemantics(
            child: Row(
              children: <Widget>[
                Expanded(child: Text('Speed event threshold', style: inter(14, color: c.text))),
                const SizedBox(width: AppSpace.sm),
                Text(shown, style: inter(14, weight: FontWeight.w700, color: c.text)),
              ],
            ),
          ),
          SizedBox(
            height: 44,
            child: DsTapTarget(
              child: MergeSemantics(
                child: Semantics(
                  label: 'Speed event threshold',
                  child: Slider(
                    min: min,
                    max: max,
                    divisions: (max - min).round() ~/ 5,
                    value: current,
                    semanticFormatterCallback: (double _) => shown,
                    onChanged: onChanged,
                    onChangeEnd: onChangeEnd,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One period of the report, inside the page's scroll view. Reloads when the threshold changes.
class ReportPeriodView extends StatefulWidget {
  const ReportPeriodView({
    super.key,
    required this.member,
    required this.period,
    required this.thresholdMps,
    required this.units,
    required this.api,
  });

  final Member member;
  final String period;
  final double thresholdMps;
  final UnitSystem units;
  final TripsApi api;

  @override
  State<ReportPeriodView> createState() => _ReportPeriodViewState();
}

class _ReportPeriodViewState extends State<ReportPeriodView> {
  TripSummary? _summary;
  TripsException? _error;
  bool _loading = true;
  int _seq = 0;

  Future<void> refresh() => _load(silent: true);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ReportPeriodView old) {
    super.didUpdateWidget(old);
    if (old.thresholdMps != widget.thresholdMps) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    final int seq = ++_seq;
    if (!silent || _summary == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final TripSummary s = await widget.api.summary(
        userId: widget.member.id,
        period: widget.period,
        speedThresholdMps: widget.thresholdMps,
      );
      if (!mounted || seq != _seq) return;
      setState(() {
        _summary = s;
        _error = null;
        _loading = false;
      });
    } on TripsException catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _loading
            ? <Widget>[
                Semantics(label: 'Loading report', child: const DsSkeletonList(rows: 4, avatar: false)),
              ]
            : dsSpaced(_body(context), AppSpace.md),
      );

  List<Widget> _body(BuildContext context) {
    if (_error != null && _summary == null) {
      return <Widget>[TripsMessageView.error(_error!, onRetry: _load)];
    }
    final TripSummary s = _summary!;
    if (s.tripCount == 0) {
      return const <Widget>[
        TripsMessageView(
          icon: OrbIcons.route,
          title: 'No trips yet',
          message: 'There are no trips in this period.',
        ),
      ];
    }
    final UnitSystem u = widget.units;
    final DrivingStats d = s.driving;
    final DsColors c = DsColors.of(context);
    final MaterialLocalizations loc = MaterialLocalizations.of(context);
    final String range = widget.period == 'day'
        ? loc.formatFullDate(s.from)
        : '${loc.formatShortDate(s.from)} - '
            '${loc.formatShortDate(s.to.subtract(const Duration(seconds: 1)))}';
    return <Widget>[
      Text(range, style: inter(13, color: c.muted)),
      if (_error != null) RetryStrip(message: '${_error!.message} Showing the last loaded report.', onRetry: _load),
      DsCard(
        child: StatGrid(
          columns: 2,
          gap: 0,
          rowGap: 16,
          valueSize: 18,
          labelSize: 12,
          minColumnWidth: 110,
          stats: <DsStat>[
            DsStat(label: 'Driving distance', value: tripDistance(u, d.distanceM, total: true)),
            DsStat(
              label: 'Drive time',
              value: shortDuration(Duration(seconds: d.driveTimeS.round())),
            ),
            DsStat(label: 'Driving trips', value: '${d.tripCount}'),
            DsStat(label: 'All trips', value: '${s.tripCount}'),
            DsStat(label: 'Top GPS speed', value: d.tripCount == 0 ? 'n/a' : u.formatSpeed(d.maxSpeedMps)),
            DsStat(label: 'Avg GPS speed', value: d.tripCount == 0 ? 'n/a' : u.formatSpeed(d.avgSpeedMps)),
            DsStat(
              label: 'Over ${u.formatSpeed(s.speedThresholdMps)}',
              value: '${d.speedEvents}${d.speedEventsTruncated ? '+' : ''} ${d.speedEvents == 1 ? 'event' : 'events'}',
            ),
            DsStat(label: 'Stops', value: '${s.stops.length}'),
          ],
        ),
      ),
      if (d.speedEventsTruncated)
        const PageNote(
          'Very busy period: speed events were counted for only part of '
          'the trips, so the real number may be higher.',
        ),
      if (s.stops.isNotEmpty) ...<Widget>[
        const DsSectionHeader('Stops'),
        PlainRows(
          children: <Widget>[
            for (final TripStop st in s.stops)
              PlainRow(
                minHeight: 48,
                icon: OrbIcons.pauseCircle,
                iconColor: c.muted,
                title: '${tripClock(context, st.arrivedAt)} - ${tripClock(context, st.departedAt)}',
                titleStyle: inter(14, color: c.text),
                trailing: Text(
                  shortDuration(Duration(seconds: st.durationS.round())),
                  style: inter(14, weight: FontWeight.w600, color: c.text),
                ),
                semanticLabel: 'Stop for '
                    '${formatTripDuration(Duration(seconds: st.durationS.round()))}'
                    ', arrived ${tripClock(context, st.arrivedAt)}, left '
                    '${tripClock(context, st.departedAt)}',
              ),
          ],
        ),
      ],
      const GpsSpeedNote(),
      const PageNote(
        'Periods follow server time (UTC), so a day or week may start '
        'part-way through your local day.',
      ),
    ];
  }
}
