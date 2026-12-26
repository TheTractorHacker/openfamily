import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/circle.dart';

/// Where the last selected map circle is remembered across launches.
abstract class CircleSelectionStore {
  static CircleSelectionStore instance = PrefsCircleSelectionStore();

  Future<String?> read();
  Future<void> write(String? circleId);
}

/// [CircleSelectionStore] backed by shared preferences. Failures are swallowed:
/// the selection then just does not persist.
class PrefsCircleSelectionStore implements CircleSelectionStore {
  static const String _key = 'map.selected_circle';

  @override
  Future<String?> read() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      return prefs.getString(_key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String? circleId) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (circleId == null) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(_key, circleId);
      }
    } catch (_) {
      // Not persisting the choice is harmless.
    }
  }
}

/// The value meaning "every circle I am in".
const String kAllCircles = 'all';

/// Which circle the map, People list and live stream are scoped to.
///
/// With zero or one circle there is nothing to choose, so [effectiveId] is
/// null and the app keeps using the legacy unscoped endpoints (nothing changes
/// visually). With several circles the selection is a circle id or
/// [kAllCircles]; it falls back to the primary circle (then the first one)
/// when the remembered circle no longer exists, e.g. it was deleted or the user
/// left it.
class CircleSelection extends ChangeNotifier {
  CircleSelection({CircleSelectionStore? store})
      : _store = store ?? CircleSelectionStore.instance;

  /// The one circle the map is scoped to right now; null when unscoped or "all circles". The map screen owns the
  /// selection and keeps this current, so screens opened on top of it show the same circle.
  static String? activeScope;

  /// Ask the map to show another circle ([kAllCircles] or an id) from a screen that does not own the selection (the
  /// Circle tab's "Switch"). The map picks it up, applies it like a tap in its own pill, and resets this to null.
  static final ValueNotifier<String?> requested = ValueNotifier<String?>(null);

  final CircleSelectionStore _store;
  List<Circle> _circles = const <Circle>[];
  String? _selected;

  /// The last circle the person picked (or the one remembered from the last launch). Kept even while a list that lacks it
  /// is showing (a stale offline copy, a refresh that has not caught up), so the choice is not lost and comes back as soon
  /// as the circle is in the list again. Only an explicit pick, or the server saying the circle is gone, changes what is
  /// stored.
  String? _preferred;
  bool _userPicked = false;

  /// Counts the picks, so that a slow [selectFresh] notices a newer one.
  int _pick = 0;
  bool _restored = false;

  List<Circle> get circles => _circles;

  /// Raw selection (a circle id, [kAllCircles] or null = default).
  String? get selectedId => _selected;

  /// The id to scope requests to, or null for the legacy unscoped behaviour.
  ///
  /// The legacy endpoints answer for the person's primary (legacy group) circle only. A single circle that is the
  /// primary one needs no scope, but a single circle that is NOT primary (one made in the app, joined by code) is
  /// invisible to them: the map would say "No family" and "You are not in a circle yet" with the circle right there
  /// in the list. So that one circle is scoped like any other.
  String? get effectiveId {
    if (_circles.isEmpty) return null;
    if (_circles.length == 1) return _circles.first.isPrimary ? null : _circles.first.id;
    return _selected;
  }

  bool get isAll => effectiveId == kAllCircles;

  /// The circle an invite made from the map is for; null is the primary circle. The invite call without a circle
  /// always means the primary one, so any other circle on the map has to be named, or the code would let people into
  /// the wrong circle. That includes a remembered circle whose list has not loaded yet.
  String? get inviteCircleId {
    final String? id = _circles.isEmpty ? _selected : effectiveId;
    if (id == null || id == kAllCircles) return null;
    return selectedCircle?.isPrimary == true ? null : id;
  }

  /// The selected circle, or null for "all" / when unscoped.
  Circle? get selectedCircle {
    final String? id = effectiveId;
    if (id == null || id == kAllCircles) return null;
    for (final Circle c in _circles) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// True when the user turned location sharing off in the selected circle.
  bool get sharingPaused {
    final Circle? c = selectedCircle;
    return c != null && !c.sharingEnabled;
  }

  /// Display name for the pill.
  String nameOr(String fallback) {
    if (isAll) return 'All circles';
    return selectedCircle?.name ?? fallback;
  }

  /// Loads the remembered selection once.
  Future<void> restore() async {
    if (_restored) return;
    _restored = true;
    final String? saved = await _store.read();
    // A list that loaded first only chose a fallback; the remembered circle still wins. A pick made meanwhile wins over both.
    if (!_userPicked && saved != null) {
      _preferred = saved;
      _selected = saved;
      _validate();
      notifyListeners();
    }
  }

  /// Replaces the circle list (after load, join, leave, delete). Returns true
  /// when the previous selection no longer exists and a fallback was chosen.
  bool update(List<Circle> circles) {
    _circles = List<Circle>.unmodifiable(circles);
    final bool fellBack = _validate();
    notifyListeners();
    return fellBack;
  }

  /// Selects [id] ([kAllCircles] or a circle in the list). Unknown ids are
  /// ignored. Returns whether the effective selection changed.
  bool select(String id) {
    if (id != kAllCircles && !_circles.any((Circle c) => c.id == id)) {
      return false;
    }
    _pick++;
    _userPicked = true;
    _preferred = id;
    if (_selected == id) {
      _persist();
      return false;
    }
    _selected = id;
    _persist();
    notifyListeners();
    return true;
  }

  bool _knows(String id) => id == kAllCircles ? _circles.length > 1 : _circles.any((Circle c) => c.id == id);

  /// [select] for a pick made on another screen, whose list may be newer than this one (a circle
  /// just created or joined there): an unknown [id] is looked up with [reload] first, which is
  /// expected to call [update]. [changed] as in [select]; [found] is false when the circle is
  /// still not there. A later pick wins over one that is still loading.
  Future<({bool found, bool changed})> selectFresh(String id, Future<void> Function() reload) async {
    final int pick = ++_pick;
    final String? before = effectiveId;
    if (!_knows(id)) {
      await reload();
      if (pick != _pick) return (found: true, changed: false);
      if (!_knows(id)) return (found: false, changed: false);
    }
    // The reload may already have brought a remembered pick back.
    return (found: true, changed: select(id) || effectiveId != before);
  }

  /// Drops temporary circles whose expiry has passed at [now] (the server has
  /// stopped serving them) and falls back like [removeCircle]. Returns true when
  /// the previous selection was among them.
  bool pruneExpired(DateTime now) {
    if (!_circles.any((Circle c) => c.isExpiredAt(now))) return false;
    return update(_circles.where((Circle c) => !c.isExpiredAt(now)).toList());
  }

  /// The soonest future expiry among the temporary circles, or null.
  DateTime? nextExpiry(DateTime now) {
    DateTime? best;
    for (final Circle c in _circles) {
      final DateTime? e = c.expiresAt;
      if (e == null || !e.isAfter(now)) continue;
      if (best == null || e.isBefore(best)) best = e;
    }
    return best;
  }

  /// Drops [id] from the list locally (the server said it is gone) and picks a
  /// fallback if it was selected.
  bool removeCircle(String id) {
    // The server said it is gone: forget it as the preferred one and remember the fallback instead.
    if (_preferred == id) _preferred = null;
    final bool fellBack = update(_circles.where((Circle c) => c.id != id).toList());
    if (_selected != null) _persist();
    return fellBack;
  }

  // Returns true when an existing selection changed (the preferred circle left the list, or came back).
  bool _validate() {
    if (_circles.isEmpty) return false;
    final String? previous = _selected;
    final String? want = _preferred ?? _selected;
    if (want == kAllCircles && _circles.length > 1) {
      _selected = want;
    } else if (want != null && _circles.any((Circle c) => c.id == want)) {
      _selected = want;
    } else {
      _selected = (_circles.firstWhere(
        (Circle c) => c.isPrimary,
        orElse: () => _circles.first,
      )).id;
    }
    return previous != null && previous != _selected;
  }

  void _persist() => _store.write(_selected);
}
