import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/member.dart';

/// Where the map camera came from, in priority order: a later, better source
/// may replace an earlier, weaker one, never the other way round.
enum StartSource { none, members, cachedOwn, freshOwn }

/// Decides where the home map starts and whether it may still move on its own.
///
/// The order is: your last known position (from disk, so it is there on a
/// cold start before anything else has loaded) -> any newer position of yours
/// (the phone's own last known fix, your last report in the roster) -> a fresh
/// fix of this phone -> only when none exists, the circle's members. An older
/// position never replaces a newer one. Once the user has taken the camera
/// (pan, pinch, a tapped member, recenter, a circle switch) nothing automatic
/// moves it again, except one re-centre after a long absence when the view was
/// still on the user's own position (see [armRecentre]).
///
/// Before this, the map started on a hard-coded default (San Francisco) and
/// later fitted ALL members' positions. In a Private circle the server roster
/// carries no positions, so the fit often had nothing (the default stayed) or
/// one remembered member far away: the map opened "somewhere random".
class StartCamera {
  StartSource _placed = StartSource.none;
  bool _userTookOver = false;
  int _takeOvers = 0;

  /// Counts [takeOver] calls, so a slow answer can tell that the user has
  /// done something else with the map meanwhile.
  int get takeOvers => _takeOvers;

  /// When the own position the camera sits on was taken (null: unknown).
  DateTime? _ownAt;

  /// [_ownAt] was ahead of this phone's clock, so it says nothing about order:
  /// a fresh fix is accepted whatever its time.
  bool _ownAtGuessed = false;

  /// The camera sits on a remembered position that is recent enough: only a
  /// fresh fix may still correct it, so live reports never drag the map along.
  bool _settled = false;

  /// The view is on the user's own position and nobody moved it since.
  bool _showsOwn = false;

  // The one re-centre after coming back to the app.
  DateTime? _recentreUntil;
  bool _awaitingFix = false;
  ({LatLng position, DateTime at})? _pending;

  /// A remembered position at most this old is as good as current.
  static const Duration recentEnough = Duration(minutes: 2);

  /// After coming back, a position at most this old is used at once; an older
  /// one waits for the fresh fix that was just requested.
  static const Duration recentreAtOnce = Duration(seconds: 30);

  /// How long after coming back the automatic re-centre may still happen.
  static const Duration recentreWindow = Duration(minutes: 1);

  /// Coming back after less than this leaves the camera alone.
  static const Duration recentreAfterAway = Duration(minutes: 1);

  StartSource get placedBy => _placed;
  bool get userTookOver => _userTookOver;

  /// Whether the view is still on the user's own position.
  bool get showsOwn => _showsOwn;

  /// The user moved the camera (or asked for a specific view): automatic
  /// placement stops for this screen's lifetime.
  void takeOver() {
    _takeOvers++;
    _userTookOver = true;
    _showsOwn = false;
    _endRecentre();
  }

  /// The user asked to be centred on their own position, taken at [at]. Call
  /// after [takeOver], when the camera goes there.
  void centredOnOwn({DateTime? at, DateTime? now}) {
    _showsOwn = true;
    final DateTime n = (now ?? DateTime.now()).toUtc();
    final DateTime? t = at?.toUtc();
    _ownAtGuessed = t != null && t.isAfter(n);
    _ownAt = _ownAtGuessed ? n : t;
  }

  /// Offers the user's own position, taken at [at]. Returns true when the
  /// camera should go there now. [fresh]: a fix just taken by this phone.
  bool offerOwn(LatLng p, {required bool fresh, DateTime? at, DateTime? now}) {
    if (!isPlausible(p)) return false;
    final DateTime n = (now ?? DateTime.now()).toUtc();
    DateTime? t = at?.toUtc() ?? (fresh ? n : null);
    // A time in the future (another device's clock) must not outrank every
    // later position.
    final bool guessed = t != null && t.isAfter(n);
    if (guessed) t = n;
    final bool newer =
        t != null && (_isNewer(t) || (fresh && _ownAtGuessed));

    if (_recentreUntil != null && n.isAfter(_recentreUntil!)) _endRecentre();
    if (_recentreUntil != null) {
      if (t == null || !newer) return false;
      if (!fresh && _awaitingFix && n.difference(t) > recentreAtOnce) {
        if (_pending == null || t.isAfter(_pending!.at)) {
          _pending = (position: p, at: t);
        }
        return false;
      }
      _recentred(t);
      _ownAtGuessed = guessed;
      return true;
    }

    if (_userTookOver) return false;
    if (_placed == StartSource.freshOwn) return false;
    if (_placed == StartSource.cachedOwn) {
      if (!newer) return false;
      if (_settled && !fresh) return false;
    }
    _placed = fresh ? StartSource.freshOwn : StartSource.cachedOwn;
    _ownAt = t;
    _ownAtGuessed = guessed;
    _settled = t != null && n.difference(t) <= recentEnough;
    _showsOwn = true;
    return true;
  }

  bool _isNewer(DateTime t) => _ownAt == null || t.isAfter(_ownAt!);

  /// The user came back after [away]. Allows one automatic re-centre on a
  /// newer own position, only when the view was still on their own position.
  /// Returns whether it is allowed.
  bool armRecentre(Duration away, {DateTime? now}) {
    if (!_showsOwn || away <= recentreAfterAway) return false;
    _recentreUntil = (now ?? DateTime.now()).toUtc().add(recentreWindow);
    _awaitingFix = true;
    _pending = null;
    return true;
  }

  /// No fresh fix came quickly: returns the newest position offered meanwhile
  /// (the camera goes there now), or null. A newer one offered later is then
  /// used directly.
  LatLng? recentreWithoutFix() {
    if (_recentreUntil == null) return null;
    _awaitingFix = false;
    final ({LatLng position, DateTime at})? p = _pending;
    if (p == null) return null;
    _recentred(p.at);
    return p.position;
  }

  void _recentred(DateTime at) {
    _endRecentre();
    _placed = StartSource.freshOwn;
    _ownAt = at;
    _ownAtGuessed = false;
  }

  void _endRecentre() {
    _recentreUntil = null;
    _awaitingFix = false;
    _pending = null;
  }

  /// Members to frame when no own position is known yet, or null when the
  /// camera must stay where it is. Only recent, plausible points count: a
  /// position remembered from days ago (or a 0,0 placeholder) never decides
  /// where the map opens.
  List<LatLng>? membersToFit(List<Member> members, {DateTime? now}) {
    if (_userTookOver || _placed != StartSource.none) return null;
    final List<LatLng> pts = fitPoints(members, now: now);
    if (pts.isEmpty) return null;
    _placed = StartSource.members;
    return pts;
  }

  /// How old a member's fix may be to count when framing the circle.
  static const Duration fitMaxAge = Duration(hours: 24);

  /// Recent, plausible member positions (for the initial fit and for an
  /// explicit circle switch).
  static List<LatLng> fitPoints(List<Member> members, {DateTime? now}) {
    final DateTime t = (now ?? DateTime.now()).toUtc();
    return <LatLng>[
      for (final Member m in members)
        if (m.position != null &&
            isPlausible(m.position!) &&
            _recent(m, t))
          m.position!,
    ];
  }

  static bool _recent(Member m, DateTime now) {
    final DateTime? at = m.fixTime ?? m.lastSeen;
    // No timestamp at all: the server sent it as current.
    if (at == null) return true;
    return now.difference(at.toUtc()) <= fitMaxAge;
  }

  /// Rejects NaN, out-of-range and the 0,0 "null island" placeholder.
  static bool isPlausible(LatLng p) {
    final double lat = p.latitude, lon = p.longitude;
    if (lat.isNaN || lon.isNaN) return false;
    if (lat < -90 || lat > 90 || lon < -180 || lon > 180) return false;
    return !(lat.abs() < 1e-6 && lon.abs() < 1e-6);
  }
}

/// This phone's last known position, kept on disk so the map can open on it
/// immediately on a cold start (before the roster, the WebSocket or a GPS fix).
class OwnPositionCache {
  OwnPositionCache._();

  static const String _key = 'map.own_last_fix.v1';

  static LatLng? _value;
  static int _savedAtMs = 0;
  static bool _loaded = false;

  /// The remembered position (null until [load] ran or when there is none).
  static LatLng? get value => _value;

  /// When [value] was taken, or null when unknown (also when the stored time
  /// is ahead of the clock: it was written while the clock was wrong).
  static DateTime? get takenAt {
    final int ms = _trustedSavedAt(DateTime.now());
    return _value == null || ms <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  /// The time of the stored fix, or 0 when it lies after [now].
  static int _trustedSavedAt(DateTime now) =>
      _savedAtMs > now.millisecondsSinceEpoch ? 0 : _savedAtMs;

  /// Reads the stored position once (cheap; call before the first frame).
  static Future<void> load() async {
    if (_loaded) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      // A fix saved while the storage was opening is newer than the stored one.
      if (_loaded) return;
      final String? raw = prefs.getString(_key);
      _loaded = true;
      if (raw == null) return;
      final List<String> parts = raw.split(',');
      if (parts.length < 2) return;
      final double? lat = double.tryParse(parts[0]);
      final double? lon = double.tryParse(parts[1]);
      if (lat == null || lon == null) return;
      final LatLng p = LatLng(lat, lon);
      if (!StartCamera.isPlausible(p)) return;
      _value = p;
      if (parts.length > 2) _savedAtMs = int.tryParse(parts[2]) ?? 0;
    } catch (_) {
      // No position: the map falls back to the next source.
    }
  }

  /// Remembers [p], a fix taken at [at] (default: now). A fix older than the
  /// remembered one never replaces it (a roster can carry your last REPORT,
  /// older than the fix this phone just took). Writes are skipped while the
  /// position barely changed and the last write is recent, so a stream of
  /// fixes costs almost nothing.
  static Future<void> save(LatLng p, {DateTime? at, DateTime? now}) async {
    if (!StartCamera.isPlausible(p)) return;
    final DateTime n = now ?? DateTime.now();
    // Never remembered as from the future: it would block every later fix.
    final int t = (at == null || at.isAfter(n) ? n : at).millisecondsSinceEpoch;
    final int savedAt = _trustedSavedAt(n);
    if (t < savedAt) return;
    final LatLng? prev = _value;
    if (prev != null &&
        const Distance().as(LengthUnit.Meter, prev, p) < 50 &&
        t - savedAt < const Duration(minutes: 10).inMilliseconds) {
      return;
    }
    _value = p;
    _savedAtMs = t;
    _loaded = true;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, '${p.latitude},${p.longitude},$t');
    } catch (_) {}
  }

  /// Forgets the position (sign-out).
  static Future<void> clear() async {
    _value = null;
    _savedAtMs = 0;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  @visibleForTesting
  static void debugReset() {
    _value = null;
    _savedAtMs = 0;
    _loaded = false;
  }
}
