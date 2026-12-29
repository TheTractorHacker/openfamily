import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

/// A position of this phone and when it was taken.
typedef OwnFix = ({LatLng position, DateTime at});

/// Wraps [geolocator] so screens can request the user's current position with
/// graceful fallback: permission denied, location services off, or a timeout
/// all resolve to `null` instead of throwing.
class LocationService {
  LocationService._();

  /// Returns the user's current position, or `null` when it can't be obtained
  /// (permission denied/denied-forever, services disabled, or a timeout).
  ///
  /// This is intentionally non-throwing so callers (the welcome hero and the
  /// place picker) can degrade to a neutral map instead of crashing.
  static Future<LatLng?> currentPosition() async =>
      (await currentFix())?.position;

  /// [currentPosition] with the time of the fix.
  /// [askPermission]: false never shows a permission prompt (the map's
  /// automatic start position must not ask; the locate button may).
  static Future<OwnFix?> currentFix({bool askPermission = true}) async {
    try {
      final bool enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled || !await _allowed(ask: askPermission)) return null;
      return _toFix(await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 10),
        ),
      ));
    } catch (_) {
      return null;
    }
  }

  /// The last position the phone itself remembers, answered at once and
  /// without using the GPS. Never asks for permission; `null` when there is
  /// none or the platform has no such memory.
  static Future<OwnFix?> lastKnownFix() async {
    try {
      if (!await _allowed(ask: false)) return null;
      final Position? p = await Geolocator.getLastKnownPosition()
          .timeout(const Duration(seconds: 2)); // never holds up the fresh fix
      return p == null ? null : _toFix(p);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _allowed({required bool ask}) async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && ask) {
      permission = await Geolocator.requestPermission();
    }
    return permission != LocationPermission.denied &&
        permission != LocationPermission.deniedForever;
  }

  static OwnFix _toFix(Position p) =>
      (position: LatLng(p.latitude, p.longitude), at: p.timestamp.toUtc());
}
