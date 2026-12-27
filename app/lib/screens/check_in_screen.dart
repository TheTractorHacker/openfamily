import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../models/alert.dart';
import '../services/speed_units.dart';
import '../models/place.dart';
import '../services/alert_reach.dart';
import '../services/alert_service.dart';
import '../services/api_client.dart';
import '../services/e2ee/private_runtime.dart';
import 'alert_status_screen.dart';
import '../services/location_service.dart';
import '../services/place_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/nobody_told.dart';
import '../widgets/safety_kit.dart';

/// Places farther than this are hidden unless nothing is closer.
const double kCheckInNearbyMeters = 1500;

/// How many places to show when none are within [kCheckInNearbyMeters].
const int kCheckInFallbackCount = 5;

/// A saved place plus its distance from the user (null when unknown).
class NearbyPlace {
  const NearbyPlace(this.place, this.meters);
  final Place place;
  final double? meters;
}

/// Sorts [places] nearest first and keeps those within [radius]; falls back to
/// the nearest [kCheckInFallbackCount]. Without a position, name order.
List<NearbyPlace> nearbyPlaces(List<Place> places, LatLng? from,
    {double radius = kCheckInNearbyMeters}) {
  if (from == null) {
    final List<Place> sorted = List<Place>.of(places)
      ..sort((Place a, Place b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return <NearbyPlace>[for (final Place p in sorted) NearbyPlace(p, null)];
  }
  const Distance d = Distance();
  final List<NearbyPlace> all = <NearbyPlace>[
    for (final Place p in places)
      NearbyPlace(p, d.as(LengthUnit.Meter, from, p.position).toDouble()),
  ]..sort((NearbyPlace a, NearbyPlace b) => a.meters!.compareTo(b.meters!));
  final List<NearbyPlace> within =
      all.where((NearbyPlace n) => n.meters! <= radius).toList();
  if (within.isNotEmpty) return within;
  return all.take(kCheckInFallbackCount).toList();
}

/// The Check In flow, reached from the map's `+` action sheet. Life360-style:
/// name your location, or tap one of the family's nearby saved places.
class CheckInScreen extends StatefulWidget {
  const CheckInScreen({
    super.key,
    this.loadPlaces,
    this.loadPosition,
    this.send,
  });

  /// Test seams; default to the real services.
  final Future<List<Place>> Function()? loadPlaces;
  final Future<LatLng?> Function()? loadPosition;

  /// Sends the check-in body and returns the server's answer.
  final Future<Object?> Function(Map<String, dynamic> body)? send;

  @override
  State<CheckInScreen> createState() => _CheckInScreenState();
}

class _CheckInScreenState extends State<CheckInScreen> {
  final TextEditingController _note = TextEditingController();
  bool _sent = false;
  String? _alertId;

  /// Nobody can get this check-in; [_noCircleReason] is the server's sentence when it refused it for that.
  bool _nobody = false;
  String? _noCircleReason;
  Map<String, dynamic> _body = const <String, dynamic>{};
  bool _sending = false;
  String? _error;
  bool _loading = true;
  String? _loadError;
  List<NearbyPlace> _nearby = const <NearbyPlace>[];
  double? _lat;
  double? _lon;

  @override
  void initState() {
    super.initState();
    // The button names the place being typed.
    _note.addListener(_noteChanged);
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _noteChanged() => setState(() {});

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final Future<LatLng?> posF =
        (widget.loadPosition ?? LocationService.currentPosition)();
    List<Place>? places;
    String? err;
    try {
      places = await (widget.loadPlaces ?? PlaceService.fetchPlaces)();
    } on SessionExpiredException {
      return;
    } catch (e) {
      err = alertErrorMessage(e);
    }
    LatLng? pos;
    try {
      pos = await posF;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _loading = false;
      _loadError = err;
      _lat = pos?.latitude;
      _lon = pos?.longitude;
      _nearby = places == null
          ? const <NearbyPlace>[]
          : nearbyPlaces(places, pos);
    });
  }

  Future<void> _checkIn(String name, {LatLng? at}) async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> body = <String, dynamic>{
        'note': name.length > 280 ? name.substring(0, 280) : name,
      };
      final double? lat = at?.latitude ?? _lat;
      final double? lon = at?.longitude ?? _lon;
      if (lat != null && lon != null) {
        body['lat'] = lat;
        body['lon'] = lon;
      }
      _body = body;
      final Object? response;
      if (widget.send != null) {
        response = await widget.send!(body);
      } else {
        response = await ApiClient.post('/alerts/check-in', body: body);
        unawaited(PrivateRuntime.instance.sealAlertPosition('checkin', body['lat'] as double?, body['lon'] as double?, note: body['note'] as String?));
      }
      if (response is Map && response['id'] is String) _alertId = response['id'] as String;
      if (!mounted) return;
      final bool nobody = nobodyTold(response);
      if (!nobody) HapticFeedback.mediumImpact();
      setState(() {
        _nobody = nobody;
        _sent = true;
        _sending = false;
      });
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        if (isNoCircleError(e)) {
          _nobody = true;
          _noCircleReason = (e as ApiException).message;
          return;
        }
        _error = 'Not sent. ${alertErrorMessage(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_nobody) {
      return NobodyToldPage(
        pageTitle: 'Check in',
        reason: _noCircleReason,
        lat: _body['lat'] as double?,
        lon: _body['lon'] as double?,
        smsText: 'Checking in: ${_body['note']}.',
        footer: <Widget>[
          DsPillButton(label: 'Done', style: DsPillStyle.tonal, onPressed: () => Navigator.of(context).pop()),
        ],
      );
    }
    if (_sent && _alertId != null) {
      return AlertStatusBody(
        pageTitle: 'Check in',
        alertId: _alertId!,
        kind: AlertKind.checkIn,
        title: 'Checked in',
        footer: <Widget>[
          DsPillButton(
            label: 'Done',
            style: DsPillStyle.tonal,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    }
    if (_sent) return _buildSent();
    return _buildForm();
  }

  void _submitTyped() {
    final String name = _note.text.trim();
    if (name.isEmpty) return;
    _checkIn(name);
  }

  String _distanceLabel(double? m) {
    if (m == null) return '';
    return '${UnitPreferenceService.units.value.formatDistance(m)} away';
  }

  Widget _buildForm() {
    final DsColors c = DsColors.of(context);
    final String typed = _note.text.trim();
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context)
          .copyWith(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag),
      child: DsScreen(
        title: 'Check in',
        // Not over the places: whoever tapped one far down the list would not see it.
        notice: _error == null ? null : ErrorNotice(_error!),
        actions: <Widget>[
          DsBusyButton(
            label: typed.isEmpty ? 'Check in' : 'Check in at $typed',
            height: 56,
            busy: _sending,
            onPressed: _sending || typed.isEmpty ? null : _submitTyped,
          ),
        ],
        children: <Widget>[
          const BodyText('Tell your circle where you are. Emergency services are **not** contacted.'),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ExcludeSemantics(
                child: Text(
                  'Name your current location',
                  style: AppType.label.copyWith(height: AppType.normalLine, color: c.text),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              DsTextField(
                semanticLabel: 'Name your current location',
                controller: _note,
                icon: OrbIcons.pin,
                iconSize: 20,
                enabled: !_sending,
                textInputAction: TextInputAction.done,
                textCapitalization: TextCapitalization.sentences,
                maxLength: 280,
                onSubmitted: (_) => _submitTyped(),
              ),
            ],
          ),
          ..._places(c),
        ],
      ),
    );
  }

  List<Widget> _places(DsColors c) {
    if (_loading) {
      return const <Widget>[
        Padding(
          padding: EdgeInsets.all(AppSpace.xxl),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_loadError != null) {
      return <Widget>[
        DsErrorState(message: 'Could not load nearby locations. $_loadError', onRetry: _load),
      ];
    }
    if (_nearby.isEmpty) {
      return const <Widget>[BodyText.note('No saved places yet. Type a name above to check in.')];
    }
    return <Widget>[
      const SectionLine('Or tap a nearby place to send it now'),
      DsRowGroup(
        metrics: DsRowMetrics.event,
        children: <Widget>[
          for (final NearbyPlace n in _nearby)
            DsListRow(
              title: n.place.name,
              subtitle: n.meters == null ? null : _distanceLabel(n.meters),
              leading: DsIconTile(
                n.place.type == 'home' ? OrbIcons.homeDoor : OrbIcons.pin,
                size: 40,
                color: c.accentInk,
              ),
              trailing: Icon(OrbIcons.sendW18, size: 20, color: _sending ? c.faint : c.accentInk, semanticLabel: 'Check in here now'),
              onTap: _sending ? null : () => _checkIn(n.place.name, at: n.place.position),
            ),
        ],
      ),
      const BodyText.note('Tapping a place checks you in there straight away and sends that place as your location.'),
    ];
  }

  Widget _buildSent() {
    return CenteredScreen(
      title: 'Check in',
      showBack: false,
      actions: <Widget>[
        DsPillButton(label: 'Done', height: 56, onPressed: () => Navigator.of(context).pop()),
      ],
      center: const CenterMessage(
        icon: OrbIcons.checkCircle,
        live: true,
        title: 'Checked in',
        message: kFamilyNotifiedLine,
      ),
    );
  }
}
