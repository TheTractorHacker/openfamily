import 'package:flutter/material.dart';

import 'package:latlong2/latlong.dart';

import '../models/member.dart';
import '../models/trip.dart';
import '../services/circle_selection.dart';
import '../services/speed_units.dart';
import '../services/trips_service.dart';
import '../theme/app_theme.dart';
import '../services/e2ee/private_runtime.dart';
import '../services/processing/primary_lanes.dart';
import '../services/processing/processing_source.dart';
import '../services/processing/result_items.dart';
import '../widgets/private_circle_widgets.dart';
import '../widgets/processing_widgets.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';
import '../widgets/trip_widgets.dart';
import 'driving_report_screen.dart';
import 'encryption_keys_screen.dart';
import 'trip_detail_screen.dart';

/// A member's trips, grouped by day, newest first.
class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key, required this.member, this.api, this.lanes});

  final Member member;

  /// Injected in tests; defaults to the running app's processing lanes.
  final PrimaryLanesLoader? lanes;

  /// Injected in tests; defaults to the real service.
  final TripsApi? api;

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  late final TripsApi _api = widget.api ?? TripsService.instance;

  int _days = 7;
  List<Trip>? _trips;
  TripsException? _error;
  bool _loading = true;
  bool _isSelf = false;
  bool _recomputing = false;

  // Private circle with processing lanes: where this member's trips come from.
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
    if (_serverView || _proc?.origin == ProcessingOrigin.server) await _load();
  }

  @override
  void initState() {
    super.initState();
    UnitPreferenceService.ensureLoaded();
    if (PrivateRuntime.primaryPrivate.value) {
      _loadLanes();
    } else {
      _load();
    }
    _api.currentUserId().then((String? id) {
      if (mounted && id != null && id == widget.member.id) {
        setState(() => _isSelf = true);
      }
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final DateTime now = DateTime.now();
    try {
      final List<Trip> trips = await _api.listTrips(
        userId: widget.member.id,
        from: now.subtract(Duration(days: _days)),
        to: now,
      );
      if (!mounted) return;
      setState(() {
        _trips = trips;
        _error = null;
        _loading = false;
      });
    } on TripsException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _recompute() async {
    setState(() => _recomputing = true);
    final DateTime now = DateTime.now();
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      await _api.compute(
        from: now.subtract(const Duration(days: 7)),
        to: now,
      );
      await _load(silent: true);
      messenger.showSnackBar(
        const SnackBar(content: Text('Trips recalculated for the last 7 days.')),
      );
    } on TripsException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _recomputing = false);
    }
  }

  void _openTrip(Trip t) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TripDetailScreen(trip: t, api: widget.api),
      ),
    );
  }

  void _openReport() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DrivingReportScreen(member: widget.member, api: widget.api),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: PrivateRuntime.primaryPrivate,
        builder: (BuildContext context, bool isPrivate, _) {
          if (!isPrivate) return _buildScreen(context);
          if (_lanesLoading) {
            return DsScreen(title: '${widget.member.name}\'s trips', backSize: 46, body: const Center(child: CircularProgressIndicator()));
          }
          if (_serverView) return _buildScreen(context);
          final MemberProcessing? p = _proc;
          if (p == null) {
            return DsScreen(
              title: 'Trips',
              backSize: 46,
              body: LanesUnavailable(
                  title: 'Could not load the trips',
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

  /// A phone-only member's trips: computed on their phone and shared sealed.
  Widget _buildPhoneOnly(BuildContext context, MemberProcessing p) {
    final String name = _procName.isEmpty ? widget.member.name : _procName;
    final DateTime from = DateTime.now().subtract(Duration(days: _days));
    final List<Trip> trips = <Trip>[
      for (final TripResult t in p.trips)
        if (t.startMs >= from.millisecondsSinceEpoch) _tripOf(t, widget.member.id)
    ];
    return ValueListenableBuilder<UnitSystem>(
      valueListenable: UnitPreferenceService.units,
      builder: (BuildContext context, UnitSystem units, _) => DsScreen(
        title: '$name\'s trips',
        backSize: 46,
        listKey: const Key('trips-phone-only'),
        children: <Widget>[
          _range((int days) => setState(() => _days = days)),
          const DsChipRow(children: <Widget>[LaneChip(server: false)]),
          const DsGap(4),
          ComputedOnPhoneNote(name: name, updatedAt: p.updatedAt),
          if (p.placeholder != null)
            WaitingForPhoneCard(name: name)
          else if (trips.isEmpty)
            const TripsMessageView(
                icon: OrbIcons.route,
                title: 'No trips in this period',
                message: 'Trips shared by their phone for this period appear here.')
          else
            for (final Trip t in trips) TripCard(trip: t, units: units, onTap: null),
          const GpsSpeedNote(),
        ],
      ),
    );
  }

  static Trip _tripOf(TripResult t, String userId) => Trip(
        id: t.id,
        userId: userId,
        startedAt: DateTime.fromMillisecondsSinceEpoch(t.startMs).toLocal(),
        endedAt: DateTime.fromMillisecondsSinceEpoch(t.endMs).toLocal(),
        durationS: t.durationS,
        distanceM: t.distanceM,
        maxSpeedMps: t.maxSpeedMps,
        avgSpeedMps: t.avgSpeedMps,
        mode: parseTripMode(t.mode),
        speedSource: 'phone',
        start: LatLng(t.startLat, t.startLon),
        end: LatLng(t.endLat, t.endLon),
      );

  Widget _range(ValueChanged<int> onDays) => DsSegmented<int>(
        options: const <int, String>{7: '7 days', 30: '30 days'},
        selected: _days,
        onChanged: onDays,
      );

  Widget _buildScreen(BuildContext context) => ValueListenableBuilder<UnitSystem>(
        valueListenable: UnitPreferenceService.units,
        builder: (BuildContext context, UnitSystem units, _) => DsScreen(
          title: '${widget.member.name}\'s trips',
          backSize: 46,
          onRefresh: () => _load(silent: true),
          trailing: <Widget>[
            if (_isSelf)
              DsIconButton(
                tooltip: 'Recalculate my trips',
                icon: OrbIcons.refresh,
                onPressed: _recomputing ? null : _recompute,
              ),
          ],
          children: <Widget>[
            _range((int days) {
              setState(() => _days = days);
              _load();
            }),
            if (_proc != null) const DsChipRow(children: <Widget>[LaneChip(server: true)]),
            PlainRows(
              children: <Widget>[
                PlainRow(
                  icon: OrbIcons.chart,
                  title: 'Driving report',
                  chevron: true,
                  semanticLabel: 'Driving report',
                  onTap: _openReport,
                ),
              ],
            ),
            ..._content(units),
          ],
        ),
      );

  List<Widget> _content(UnitSystem units) {
    if (_loading) {
      return <Widget>[
        Semantics(label: 'Loading trips', child: const DsSkeletonList(rows: 4, avatar: false)),
      ];
    }
    if (_error != null && _trips == null) {
      return <Widget>[TripsMessageView.error(_error!, onRetry: _load)];
    }
    final List<Trip> trips = _trips ?? const <Trip>[];
    if (trips.isEmpty) {
      return const <Widget>[
        TripsMessageView(
          icon: OrbIcons.route,
          title: 'No trips yet',
          message: 'Trips show up after a few minutes of movement with sharing on.',
        ),
      ];
    }
    return <Widget>[
      if (_error != null) RetryStrip(message: '${_error!.message} Showing the last loaded trips.', onRetry: _load),
      for (final TripDay d in groupTripsByDay(trips)) ...<Widget>[
        DsSectionHeader(MaterialLocalizations.of(context).formatFullDate(d.day)),
        for (final Trip t in d.trips) TripCard(trip: t, units: units, onTap: () => _openTrip(t)),
      ],
      const GpsSpeedNote(),
    ];
  }
}
