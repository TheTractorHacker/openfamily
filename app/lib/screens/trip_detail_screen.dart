import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../widgets/openfamily_map_layers.dart';
import '../models/trip.dart';
import '../models/trip_report.dart';
import '../services/speed_units.dart';
import '../services/trips_service.dart';
import '../theme/app_theme.dart';
import '../widgets/drive_kit.dart';
import '../widgets/driving_event_chips.dart';
import '../widgets/ds/ds.dart';
import '../widgets/trip_widgets.dart';

/// One trip: stats from the list row immediately, the route from the API.
class TripDetailScreen extends StatefulWidget {
  const TripDetailScreen({
    super.key,
    required this.trip,
    this.api,
    this.tileProvider,
  });

  final Trip trip;
  final TripsApi? api;
  final TileProvider? tileProvider;

  @override
  State<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends State<TripDetailScreen> {
  late final TripsApi _api = widget.api ?? TripsService.instance;

  TripDetail? _detail;
  List<TripStop> _stops = const <TripStop>[];
  TripsException? _error;
  bool _loading = true;
  bool _isSelf = false;
  bool? _passengerOverride;
  bool _busy = false;
  String? _actionError;
  final Map<String, bool> _dismissedOverride = <String, bool>{};

  @override
  void initState() {
    super.initState();
    UnitPreferenceService.ensureLoaded();
    _load();
    _api.currentUserId().then((String? id) {
      if (mounted && id != null && id == widget.trip.userId) {
        setState(() => _isSelf = true);
      }
    });
  }

  bool get _passenger => _passengerOverride ?? _detail?.passenger ?? false;

  bool _isDismissed(TripEvent e) => _dismissedOverride[e.id] ?? e.dismissed;

  Future<void> _togglePassenger() async {
    final bool next = !_passenger;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await _api.setPassenger(widget.trip.id, next);
      if (!mounted) return;
      setState(() => _passengerOverride = next);
      // Reload so the event list matches what the server now counts.
      await _load();
    } on TripsException catch (e) {
      if (mounted) setState(() => _actionError = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleDismiss(TripEvent e) async {
    final bool next = !_isDismissed(e);
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await _api.setEventDismissed(e.id, next);
      if (mounted) setState(() => _dismissedOverride[e.id] = next);
    } on TripsException catch (err) {
      if (mounted) setState(() => _actionError = err.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final TripDetail d = await _api.getTrip(widget.trip.id);
      if (!mounted) return;
      setState(() {
        _detail = d;
        _loading = false;
      });
      _loadStops(d.trip);
    } on TripsException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// Best effort: stops are the gaps right before and after this trip in the
  /// day's report. Failures just mean no stop markers.
  Future<void> _loadStops(Trip t) async {
    try {
      final TripSummary s = await _api.summary(
        userId: t.userId,
        period: 'day',
        date: t.startedAt,
      );
      const Duration slack = Duration(seconds: 2);
      final List<TripStop> near = s.stops.where((TripStop p) {
        return (p.departedAt.difference(t.startedAt)).abs() <= slack ||
            (p.arrivedAt.difference(t.endedAt)).abs() <= slack;
      }).toList();
      if (mounted) setState(() => _stops = near);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final Trip t = _detail?.trip ?? widget.trip;
    return ValueListenableBuilder<UnitSystem>(
      valueListenable: UnitPreferenceService.units,
      builder: (BuildContext context, UnitSystem units, _) => DsScreen(
        title: '${tripModeLabel(t.mode)} trip',
        backSize: 46,
        onRefresh: _load,
        children: <Widget>[
          _routeSection(t),
          _summary(context, t, units),
          const GpsSpeedNote(),
        ],
      ),
    );
  }

  Widget _routeSection(Trip t) {
    if (_loading) {
      return Semantics(
        label: 'Loading route',
        child: const DsSkeleton(height: 262, radius: AppRadius.lg),
      );
    }
    if (_error != null) return TripsMessageView.error(_error!, onRetry: _load);
    return TripRouteMap(
      trip: t,
      route: _detail!.route,
      stops: _stops,
      events: _detail!.events,
      tileProvider: widget.tileProvider,
    );
  }

  /// A part of the card under a hairline.
  Widget _part(BuildContext context, List<Widget> children) => Container(
        padding: const EdgeInsets.only(top: AppSpace.md),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: DsColors.of(context).divider))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _summary(BuildContext context, Trip t, UnitSystem units) {
    final DsColors c = DsColors.of(context);
    final Widget time = Text(tripTimeRange(context, t), style: inter(16, weight: FontWeight.w700, color: c.text));
    return DsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: dsSpaced(<Widget>[
          // Large text: the time range goes under the badge instead of wrapping beside it.
          if (largeText(context)) ...<Widget>[
            Align(alignment: Alignment.centerLeft, child: TripModeBadge(mode: t.mode)),
            const DsGap(8),
            time,
          ] else
            Row(
              children: <Widget>[
                TripModeBadge(mode: t.mode),
                const SizedBox(width: AppSpace.md),
                Expanded(child: time),
              ],
            ),
          StatGrid(stats: tripStats(t, units)),
          if (_isSelf && t.mode == TripMode.driving) _passengerSection(context),
          if (_actionError != null)
            Semantics(
              liveRegion: true,
              child: Para(_actionError!, style: inter(13, line: 1.45, color: c.dangerLink)),
            ),
          if (_detail != null && _detail!.events.isNotEmpty) _eventsSection(context, _detail!.events, units),
          if (_stops.isNotEmpty)
            _part(context, <Widget>[
              _partTitle(context, 'Stops next to this trip'),
              for (final TripStop s in _stops)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.sm),
                  child: Row(
                    children: <Widget>[
                      Icon(OrbIcons.pauseCircle, size: 18, color: c.warningAccent),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Text(
                          '${shortDuration(Duration(seconds: s.durationS.round()))}'
                          ' stop, ${tripClock(context, s.arrivedAt)} - '
                          '${tripClock(context, s.departedAt)}',
                          style: inter(14, color: c.text),
                        ),
                      ),
                    ],
                  ),
                ),
            ]),
        ], 14),
      ),
    );
  }

  Widget _partTitle(BuildContext context, String text) => Semantics(
        header: true,
        child: Text(text, style: inter(15, weight: FontWeight.w700, color: DsColors.of(context).text)),
      );

  Widget _passengerSection(BuildContext context) {
    final bool p = _passenger;
    return _part(context, <Widget>[
      Para(
        p
            ? 'Marked as passenger. Braking, speeding and phone use '
                'from this drive are not counted in your report or '
                'score.'
            : 'Were you a passenger? Mark it and this drive\'s events '
                'will not count against you.',
        style: inter(13, line: 1.45, color: DsColors.of(context).textSecondary),
      ),
      const SizedBox(height: AppSpace.s10),
      Align(
        alignment: Alignment.centerLeft,
        child: DsPillButton.small(
          label: p ? 'Undo passenger' : 'I was a passenger',
          fontSize: 14,
          padding: 17,
          onPressed: _busy ? null : _togglePassenger,
        ),
      ),
    ]);
  }

  Widget _eventsSection(BuildContext context, List<TripEvent> events, UnitSystem units) {
    final bool anyPhone = events.any((TripEvent e) => e.kind == DrivingEventKind.phoneUse);
    return _part(context, <Widget>[
      _partTitle(context, 'Driving events'),
      for (final TripEvent e in events) _eventRow(context, e, units),
      const SizedBox(height: AppSpace.s10),
      PageNote(
        anyPhone
            ? 'Braking and speeding are estimated from GPS. Phone use is '
                'an estimate from screen unlocks and phone motion while '
                'the car moves; no apps or content are seen.'
            : 'Estimated from GPS',
      ),
    ]);
  }

  Widget _eventRow(BuildContext context, TripEvent e, UnitSystem units) {
    final DsColors c = DsColors.of(context);
    final String? detail = eventMagnitudeText(e, units);
    final bool phone = e.kind == DrivingEventKind.phoneUse;
    final bool dismissed = phone && _isDismissed(e);
    final Widget? note = dismissed
        ? Text('False alarm, not counted', style: inter(12, color: c.muted))
        : phone && e.possibleFalseAlarm
            ? Text('Possible false alarm', style: inter(12, color: c.warningAccent))
            : null;
    final Widget? action = phone && _isSelf
        ? DsPillButton.small(
            label: dismissed ? 'Count it again' : 'Not me / false alarm',
            fontSize: 14,
            padding: 13,
            onPressed: _busy ? null : () => _toggleDismiss(e),
          )
        : null;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.s10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ExcludeSemantics(child: EventIconDisc(kind: e.kind, size: 28, iconSize: 16)),
          const SizedBox(width: AppSpace.s10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Semantics(
                  container: true,
                  excludeSemantics: true,
                  label: '${e.kind.label} at ${tripClock(context, e.startedAt)}'
                      '${detail == null ? '' : ', $detail'}'
                      '${phone ? '' : ', estimated from GPS'}'
                      '${dismissed ? ', marked as false alarm, not counted' : ''}'
                      '${!dismissed && e.possibleFalseAlarm ? ', possible false alarm' : ''}',
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppSpace.xs),
                    child: Para(
                      '${e.kind.label}, ${tripClock(context, e.startedAt)}'
                      '${detail == null ? '' : ' \u00b7 $detail'}',
                      style: inter(14, weight: FontWeight.w600, line: 1.4, color: dismissed ? c.muted : c.text)
                          .copyWith(decoration: dismissed ? TextDecoration.lineThrough : null),
                    ),
                  ),
                ),
                if (note != null || action != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.xs),
                    child: Wrap(
                      spacing: AppSpace.sm,
                      runSpacing: AppSpace.xs,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[note ?? const SizedBox.shrink(), if (action != null) action],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Route polyline with start / end / stop markers on the app's tile layer.
class TripRouteMap extends StatelessWidget {
  const TripRouteMap({
    super.key,
    this.tileProvider,
    required this.trip,
    required this.route,
    this.stops = const <TripStop>[],
    this.events = const <TripEvent>[],
    this.height = 260,
  });

  final Trip trip;
  final List<TripRoutePoint> route;
  final List<TripStop> stops;
  final List<TripEvent> events;
  final double height;

  /// Overridable so tests need no network.
  final TileProvider? tileProvider;

  List<LatLng> get _line => route.length >= 2
      ? route.map((TripRoutePoint p) => p.position).toList()
      : <LatLng>[trip.start, trip.end];

  @override
  Widget build(BuildContext context) {
    final List<LatLng> line = _line;
    final List<LatLng> all = <LatLng>[...line, ...stops.map((s) => s.position)];
    double minLat = all.first.latitude, maxLat = minLat;
    double minLon = all.first.longitude, maxLon = minLon;
    for (final LatLng p in all) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }
    final bool tiny = (maxLat - minLat) < 0.0005 && (maxLon - minLon) < 0.0005;
    final LatLng start = line.first;
    final LatLng end = line.last;
    return Semantics(
      label: 'Map of the ${tripModeLabel(trip.mode).toLowerCase()} trip route '
          'from start to end',
      child: DsCard(
        clip: true,
        padding: EdgeInsets.zero,
        child: SizedBox(
          height: height,
          child: FlutterMap(
            options: MapOptions(
              backgroundColor: mapBackground(context),
              initialCenter: LatLng(
                (minLat + maxLat) / 2,
                (minLon + maxLon) / 2,
              ),
              initialZoom: 15,
              initialCameraFit: tiny
                  ? null
                  : CameraFit.bounds(
                      bounds: LatLngBounds(
                        LatLng(minLat, minLon),
                        LatLng(maxLat, maxLon),
                      ),
                      padding: const EdgeInsets.all(40),
                    ),
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
            ),
            children: <Widget>[
              OpenFamilyTileLayer(tileProvider: tileProvider),
              PolylineLayer(
                polylines: <Polyline>[
                  Polyline(
                    points: line,
                    color: DsColors.of(context).trail,
                    strokeWidth: 5,
                    borderColor: const Color(0xFFFAFAFA),
                    borderStrokeWidth: 3,
                  ),
                ],
              ),
              MarkerLayer(
                markers: <Marker>[
                  for (final TripStop s in stops)
                    Marker(
                      point: s.position,
                      width: _Pin.size,
                      height: _Pin.size,
                      child: const _Pin(
                        glyph: _PinGlyph.stop,
                        color: Color(0xFFFBBF24),
                        label: 'Stop',
                      ),
                    ),
                  for (final TripEvent e in events)
                    if (e.position != null)
                      Marker(
                        point: e.position!,
                        width: _Pin.size,
                        height: _Pin.size,
                        child: _Pin(
                          glyph: _PinGlyph.of(e.kind),
                          color: eventColor(e.kind),
                          label: '${e.kind.label} (estimated)',
                        ),
                      ),
                  Marker(
                    point: start,
                    width: _Pin.size,
                    height: _Pin.size,
                    child: const _Pin(
                      glyph: _PinGlyph.start,
                      color: Color(0xFF22C55E),
                      label: 'Trip start',
                    ),
                  ),
                  Marker(
                    point: end,
                    width: _Pin.size,
                    height: _Pin.size,
                    child: const _Pin(
                      glyph: _PinGlyph.end,
                      color: Color(0xFFF87171),
                      label: 'Trip end',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What a pin on the route map says.
enum _PinGlyph {
  start,
  end,
  stop,
  speeding,
  phoneUse,
  rapidAccel,
  hardBrake;

  static _PinGlyph of(DrivingEventKind kind) => switch (kind) {
        DrivingEventKind.speeding => speeding,
        DrivingEventKind.phoneUse => phoneUse,
        DrivingEventKind.rapidAccel => rapidAccel,
        DrivingEventKind.hardBrake => hardBrake,
      };

  /// The glyph in the 24 x 24 box of the icon set.
  Path get path => switch (this) {
        start => Path()..addPolygon(const <Offset>[Offset(8, 5), Offset(8, 19), Offset(19, 12)], true),
        end => Path()..addPolygon(const <Offset>[Offset(5, 12), Offset(9, 16), Offset(19, 6)], false),
        stop => Path()
          ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 9))
          ..addPolygon(const <Offset>[Offset(10, 9), Offset(10, 15)], false)
          ..addPolygon(const <Offset>[Offset(14, 9), Offset(14, 15)], false),
        speeding => Path()
          ..moveTo(4, 17)
          ..arcToPoint(const Offset(20, 17), radius: const Radius.circular(8), largeArc: true)
          ..addPolygon(const <Offset>[Offset(12, 17), Offset(16, 12)], false),
        phoneUse => Path()
          ..addRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(7, 3, 10, 18), const Radius.circular(2)))
          ..addPolygon(const <Offset>[Offset(11, 18), Offset(13, 18)], false),
        rapidAccel => Path()
          ..addPolygon(
            const <Offset>[
              Offset(13, 3), Offset(5, 14), Offset(11, 14), Offset(10, 21), Offset(18, 10), Offset(12, 10), //
            ],
            true,
          ),
        hardBrake => Path()
          ..addPolygon(
            const <Offset>[
              Offset(8, 3), Offset(16, 3), Offset(21, 8), Offset(21, 16), //
              Offset(16, 21), Offset(8, 21), Offset(3, 16), Offset(3, 8),
            ],
            true,
          )
          ..addPolygon(const <Offset>[Offset(12, 8), Offset(12, 13)], false)
          ..addPolygon(const <Offset>[Offset(12, 16), Offset(12, 16.8)], false),
      };
}

/// A 28 dp pin: a disc with a white edge. The map glyphs are drawn heavier than the icon
/// font's so they stay readable over the tiles.
class _Pin extends StatelessWidget {
  const _Pin({required this.glyph, required this.color, required this.label});

  static const double size = 28;

  final _PinGlyph glyph;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        excludeSemantics: true,
        child: CustomPaint(painter: _PinPainter(glyph, color)),
      );
}

class _PinPainter extends CustomPainter {
  const _PinPainter(this.glyph, this.color);

  final _PinGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    canvas
      ..drawCircle(center, 13, Paint()..color = color)
      ..drawCircle(
        center,
        13,
        Paint()
          ..color = kMapPaper
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      )
      ..translate(center.dx - 8, center.dy - 8)
      ..scale(16 / 24)
      ..drawPath(
        glyph.path,
        Paint()
          ..color = AppColors.onAccent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6,
      );
  }

  @override
  bool shouldRepaint(_PinPainter old) => old.glyph != glyph || old.color != color;
}
