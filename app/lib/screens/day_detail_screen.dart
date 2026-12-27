import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Circle;

import '../widgets/openfamily_map_layers.dart';
import '../models/circle.dart';
import '../models/member.dart';
import '../services/api_client.dart';
import '../services/circle_service.dart';
import '../services/family_service.dart';
import '../services/history_service.dart';
import '../services/place_audience.dart';
import '../services/place_service.dart';
import '../services/speed_units.dart';
import '../theme/app_theme.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';
import '../widgets/member_avatar_bubble.dart';
import '../widgets/trips_entry_button.dart';

/// Location-history timeline for a member: a map trail plus named family
/// places and unnamed stops for a chosen day.
class DayDetailScreen extends StatefulWidget {
  const DayDetailScreen({super.key, required this.member, this.loader, this.canManageLoader, this.today, this.tileProvider});

  final Member member;

  /// Replace the network loads (tests and pictures).
  final Future<MemberHistory> Function(String memberId, DateTime day)? loader;
  final Future<bool> Function()? canManageLoader;

  /// Overrides "today" and the base-map tiles (tests and pictures).
  final DateTime? today;
  final TileProvider? tileProvider;

  @override
  State<DayDetailScreen> createState() => _DayDetailScreenState();
}

class _DayDetailScreenState extends State<DayDetailScreen> {
  final MapController _mapController = MapController();
  final FamilyService _familyService = FamilyService();

  late DateTime _day;
  MemberHistory? _history;
  String? _error;
  bool _loading = true;
  bool _canManage = false;
  bool _mapReady = false;

  // Read each time: the app can stay alive across midnight.
  DateTime get _today {
    final DateTime now = widget.today ?? DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime get _oldest => DateTime(_today.year, _today.month, _today.day - 89);

  @override
  void initState() {
    super.initState();
    _day = _today;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<dynamic> results = await Future.wait<dynamic>(<Future<dynamic>>[
        widget.loader?.call(widget.member.id, _day) ??
            HistoryService.fetchDay(memberId: widget.member.id, day: _day),
        widget.canManageLoader?.call() ??
            _familyService.fetchFamilyOrSelf().then((FamilyInfo f) => f.role != 'child'),
      ]);
      if (!mounted) return;
      final MemberHistory history = results[0] as MemberHistory;
      setState(() {
        _history = history;
        _canManage = results[1] as bool;
        _loading = false;
      });
      _fitTrail();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Couldn\'t load history. Please try again.';
        _loading = false;
      });
    }
  }

  void _shiftDay(int days) {
    final DateTime next = _day.add(Duration(days: days));
    final DateTime clamped = DateTime(next.year, next.month, next.day);
    if (clamped.isAfter(_today) || clamped.isBefore(_oldest)) return;
    setState(() => _day = clamped);
    _load();
  }

  void _fitTrail() {
    if (!_mapReady) return;
    final List<LatLng> coords = _trailCoordinates();
    if (coords.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        _mapController.fitCamera(
          CameraFit.coordinates(
            coordinates: coords,
            padding: const EdgeInsets.all(28),
            maxZoom: 16,
          ),
        );
      } catch (_) {
        // Map may not be attached yet on the first frame.
      }
    });
  }

  List<LatLng> _trailCoordinates() {
    final MemberHistory? history = _history;
    if (history == null) return <LatLng>[];
    if (history.trail.isNotEmpty) {
      return history.trail.map((HistoryTrailPoint p) => p.position).toList();
    }
    return history.visits.map((HistoryVisit v) => v.position).toList();
  }

  Future<void> _saveStop(HistoryVisit visit) async {
    final _SavePlaceResult? result = await showDsDialog<_SavePlaceResult>(
      context,
      builder: (BuildContext context) => _SavePlaceDialog(visit: visit),
    );
    if (result == null || !mounted) return;
    try {
      await PlaceService.createPlace(
        name: result.name,
        type: result.type,
        lat: visit.position.latitude,
        lon: visit.position.longitude,
        radiusMeters: _saveRadiusMeters,
        circleId: result.circle?.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${result.name} saved for ${result.circle?.name ?? 'the family'}')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is ApiException ? e.message : 'Couldn\'t save this place.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final MemberHistory? history = _history;
    return DsScreen(
      title: 'Day Detail',
      backSize: 46,
      maxWidth: 760,
      trailing: <Widget>[TripsAppBarAction(member: widget.member)],
      children: <Widget>[
        _Header(
          member: widget.member,
          day: _day,
          canGoBack: _day.isAfter(_oldest),
          canGoForward: _day.isBefore(_today),
          onBack: () => _shiftDay(-1),
          onForward: () => _shiftDay(1),
        ),
        if (_loading)
          Semantics(label: 'Loading history', child: const DsSkeletonList(rows: 4))
        else if (_error != null)
          DsErrorState(
            icon: OrbIcons.cloudOff,
            title: 'Could not load history',
            message: _error!,
            onRetry: _load,
          )
        else if (history == null || history.isEmpty)
          const QuietEmpty(
            icon: OrbIcons.history,
            title: 'No location history',
            message: 'No location history for this day.',
          )
        else ...<Widget>[
          _TrailMap(
            member: widget.member,
            history: history,
            mapController: _mapController,
            tileProvider: widget.tileProvider,
            onMapReady: () {
              _mapReady = true;
              _fitTrail();
            },
          ),
          const DsGap(AppSpace.lg),
          Column(
            children: <Widget>[
              for (int i = 0; i < history.visits.length; i++)
                _TimelineEntry(
                  visit: history.visits[i],
                  isLast: i == history.visits.length - 1,
                  canSave: _canManage && history.visits[i].isStop,
                  onSave: () => _saveStop(history.visits[i]),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.member,
    required this.day,
    required this.canGoBack,
    required this.canGoForward,
    required this.onBack,
    required this.onForward,
  });

  final Member member;
  final DateTime day;
  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onBack;
  final VoidCallback onForward;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool large = largeText(context, 1.6);
    final Widget nav = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        DsIconButton(tooltip: 'Previous day', icon: OrbIcons.backW18, onPressed: canGoBack ? onBack : null),
        const SizedBox(width: AppSpace.s10),
        DsIconButton(tooltip: 'Next day', icon: OrbIcons.chevronRightW18, onPressed: canGoForward ? onForward : null),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            StatusAvatar(member: member, size: 44, plain: true, fontSize: 16),
            const SizedBox(width: AppSpace.s10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Semantics(
                    header: true,
                    child: Text(member.name, style: inter(16, weight: FontWeight.w700, color: c.text)),
                  ),
                  Text(_formatDate(day), style: inter(13, color: c.muted)),
                ],
              ),
            ),
            if (!large) ...<Widget>[const SizedBox(width: AppSpace.s10), nav],
          ],
        ),
        if (large)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.sm),
            child: Align(alignment: Alignment.centerRight, child: nav),
          ),
      ],
    );
  }
}

class _TrailMap extends StatelessWidget {
  const _TrailMap({
    required this.member,
    required this.history,
    required this.mapController,
    required this.onMapReady,
    this.tileProvider,
  });

  final Member member;
  final MemberHistory history;
  final MapController mapController;
  final VoidCallback onMapReady;
  final TileProvider? tileProvider;

  @override
  Widget build(BuildContext context) {
    final Color violet = DsColors.of(context).trail;
    final List<LatLng> trail =
        history.trail.map((HistoryTrailPoint p) => p.position).toList();
    final LatLng center = trail.isNotEmpty
        ? trail[trail.length ~/ 2]
        : (member.position ?? const LatLng(0, 0));

    return Semantics(
      label: 'Map of ${member.name}\'s location trail for this day',
      child: DsCard(
        clip: true,
        padding: EdgeInsets.zero,
        child: SizedBox(
          height: 200,
          width: double.infinity,
          child: FlutterMap(
            mapController: mapController,
            options: MapOptions(
              backgroundColor: mapBackground(context),
              initialCenter: center,
              initialZoom: 13,
              onMapReady: onMapReady,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
            ),
            children: <Widget>[
              OpenFamilyTileLayer(tileProvider: tileProvider),
              if (trail.length >= 2)
                PolylineLayer(
                  polylines: <Polyline>[
                    Polyline(
                      points: trail,
                      color: violet,
                      strokeWidth: 4,
                      // White casing under the stroke keeps the trail readable on
                      // busy urban tiles (roads/place labels) regardless of the
                      // fill color — same trick Strava/Google trails use.
                      borderColor: kMapPaper,
                      borderStrokeWidth: 4,
                    ),
                  ],
                ),
              MarkerLayer(
                markers: <Marker>[
                  for (final HistoryVisit visit in history.visits)
                    if (!visit.isTransit)
                      Marker(
                        point: visit.position,
                        width: 23,
                        height: 23,
                        child: Semantics(
                          label: visit.placeName,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: kMapPaper,
                              border: Border.all(color: violet, width: 3),
                            ),
                          ),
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

class _TimelineEntry extends StatelessWidget {
  const _TimelineEntry({
    required this.visit,
    required this.isLast,
    required this.canSave,
    required this.onSave,
  });

  final HistoryVisit visit;
  final bool isLast;
  final bool canSave;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Duration stay = visit.departedAt.difference(visit.arrivedAt);
    // Large text: the time goes above the place instead of beside it.
    final bool large = largeText(context);
    final Widget time = Text(
      _formatTime(visit.arrivedAt.toLocal()),
      textAlign: large ? TextAlign.left : TextAlign.right,
      style: inter(13, weight: FontWeight.w600, color: c.muted),
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (!large) ...<Widget>[
              SizedBox(
                width: MediaQuery.textScalerOf(context).scale(64),
                child: Padding(padding: const EdgeInsets.only(top: 1), child: time),
              ),
              const SizedBox(width: AppSpace.md),
            ],
            SizedBox(
              width: 12,
              child: Column(
                children: <Widget>[
                  Container(
                    width: 12,
                    height: 12,
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: visit.isTransit ? c.muted : c.accentInk,
                    ),
                  ),
                  if (!isLast) Expanded(child: Container(width: 2, color: c.borderStrong)),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (large) time,
                    Text(visit.placeName, style: inter(15, weight: FontWeight.w600, color: c.text)),
                    if (stay.inMinutes >= 1) Text(_formatDuration(stay), style: inter(12, color: c.muted)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AppSpace.md),
            Icon(_visitIcon(visit), size: 18, color: c.muted),
            if (canSave) ...<Widget>[
              const SizedBox(width: AppSpace.md),
              DsIconButton(
                tooltip: 'Save as place',
                icon: OrbIcons.pinAdd,
                color: c.accentInk,
                fill: c.raised,
                borderColor: c.borderStrong,
                onPressed: onSave,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SavePlaceResult {
  const _SavePlaceResult({required this.name, required this.type, this.circle});
  final String name;
  final String type;

  /// Null is the whole family.
  final Circle? circle;
}

class _SavePlaceDialog extends StatefulWidget {
  const _SavePlaceDialog({required this.visit});

  final HistoryVisit visit;

  @override
  State<_SavePlaceDialog> createState() => _SavePlaceDialogState();
}

class _SavePlaceDialogState extends State<_SavePlaceDialog> {
  late final TextEditingController _name;
  String _type = 'custom';

  /// Null until the circles are known (or when they cannot be loaded).
  PlaceAudience? _audience;
  Circle? _circle;
  bool _circleMissing = false;

  static const List<String> _types = <String>[
    'home',
    'work',
    'school',
    'gym',
    'custom',
  ];

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.visit.placeName == 'Stopped'
        ? ''
        : widget.visit.placeName);
    _loadCircles();
  }

  Future<void> _loadCircles() async {
    try {
      final PlaceAudience a = PlaceAudience(await CircleService.instance.listCircles());
      if (!mounted) return;
      setState(() {
        _audience = a;
        _circle = a.preselected;
      });
    } catch (_) {
      // No choice then; the server decides.
    }
  }

  bool get _noFamily => _audience?.hasFamily == false && _audience!.circles.isNotEmpty;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  static String _label(String t) => '${t[0].toUpperCase()}${t.substring(1)}';

  void _submit() {
    final String name = _name.text.trim();
    if (name.isEmpty) return;
    if (_noFamily && _circle == null) {
      setState(() => _circleMissing = true);
      return;
    }
    Navigator.of(context).pop(_SavePlaceResult(name: name, type: _type, circle: _circle));
  }

  Widget _shareWithField() {
    final Map<String, String> options = <String, String>{
      if (!_noFamily) '': 'Whole family',
      for (final Circle c in _audience!.circles) c.id: c.name,
    };
    return DsSelectField(
      key: const ValueKey<String>('share-with'),
      label: 'Share with',
      value: _circle?.name ?? options[''] ?? 'Choose a circle',
      placeholder: _noFamily && _circle == null,
      helper: _circleMissing ? 'Choose a circle first.' : null,
      onTap: () async {
        final String? v = await showDsPicker<String>(
          context,
          title: 'Share with',
          options: options,
          selected: _circle?.id ?? '',
        );
        if (v == null || !mounted) return;
        setState(() {
          _circleMissing = false;
          _circle = v.isEmpty ? null : _audience!.circles.firstWhere((Circle c) => c.id == v);
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget cancel = DsPillButton.secondary(
      label: 'Cancel',
      height: 48,
      fontSize: 14,
      radius: AppRadius.md,
      onPressed: () => Navigator.of(context).pop(),
    );
    final Widget save = DsPillButton(label: 'Save', height: 48, onPressed: _submit);
    return DsDialog(
      title: _noFamily ? 'Save as a place' : 'Save as family place',
      titleStyle: inter(18, weight: FontWeight.w700),
      gap: AppSpace.s14,
      insetPadding: const EdgeInsets.all(AppSpace.xxl),
      padding: const EdgeInsets.all(AppSpace.xl),
      children: <Widget>[
        DsTextField(
          inset: 0,
          label: 'Name',
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          hint: 'Coffee shop',
          onSubmitted: (_) => _submit(),
        ),
        DsSelectField(
          label: 'Type',
          value: _label(_type),
          onTap: () async {
            final String? v = await showDsPicker<String>(
              context,
              title: 'Type',
              options: <String, String>{for (final String t in _types) t: _label(t)},
              selected: _type,
            );
            if (v != null && mounted) setState(() => _type = v);
          },
        ),
        if (_audience?.circles.isNotEmpty ?? false) _shareWithField(),
        Text(
          'Types: Home, Work, School, Gym, Custom. Saved with a '
          '${UnitPreferenceService.units.value.formatRadius(_saveRadiusMeters)} alert area.',
          style: inter(12, color: DsColors.of(context).muted),
        ),
        if (largeText(context)) ...<Widget>[save, cancel] else
          Row(
            children: <Widget>[
              Expanded(flex: 78, child: cancel),
              const SizedBox(width: AppSpace.s10),
              Expanded(flex: 67, child: save),
            ],
          ),
      ],
    );
  }
}

/// Alert area of a place saved from the timeline (500 ft).
const double _saveRadiusMeters = 152.4;

IconData _visitIcon(HistoryVisit visit) {
  if (visit.isStop) return OrbIcons.pin;
  if (visit.isPlace) return placeGlyph(visit.placeType);
  return switch (visit.placeType) {
    'driving' => OrbIcons.car,
    'cycling' => OrbIcons.bike,
    'walking' => OrbIcons.walk,
    _ => OrbIcons.route,
  };
}

String _formatTime(DateTime t) {
  final int hour12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final String minute = t.minute.toString().padLeft(2, '0');
  final String ampm = t.hour < 12 ? 'AM' : 'PM';
  return '$hour12:$minute $ampm';
}

String _formatDate(DateTime d) {
  const List<String> months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

String _formatDuration(Duration d) {
  if (d.inHours >= 1) {
    final int hours = d.inHours;
    final int mins = d.inMinutes.remainder(60);
    if (mins == 0) return hours == 1 ? '1 hr' : '$hours hrs';
    return '${hours}h ${mins}m';
  }
  return '${d.inMinutes} min';
}
