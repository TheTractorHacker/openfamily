import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/services/map_start_camera.dart';
import 'package:shared_preferences/shared_preferences.dart';

final DateTime _now = DateTime.utc(2026, 11, 9, 12);

Member _m(String id, LatLng? p, {DateTime? at}) => Member(
      id: id,
      name: id,
      position: p,
      status: MemberStatus.normal,
      batteryPercent: 80,
      address: '',
      fixTime: at,
    );

void main() {
  const LatLng home = LatLng(52.37, 4.89);
  const LatLng far = LatLng(40.0, -74.0);

  group('StartCamera order: cached own -> fresh fix -> members', () {
    test('a remembered own position wins over the circle', () {
      final StartCamera s = StartCamera();
      expect(s.offerOwn(home, fresh: false), isTrue);
      expect(s.membersToFit(<Member>[_m('a', far, at: _now)], now: _now), isNull);
      expect(s.placedBy, StartSource.cachedOwn);
    });

    test('a fresh fix replaces a remembered one, never the other way round', () {
      final StartCamera s = StartCamera();
      expect(s.offerOwn(home, fresh: false), isTrue);
      expect(s.offerOwn(const LatLng(52.38, 4.9), fresh: true), isTrue);
      expect(s.offerOwn(far, fresh: false), isFalse);
      expect(s.offerOwn(far, fresh: true), isFalse, reason: 'one fresh centring only');
      expect(s.placedBy, StartSource.freshOwn);
    });

    test('without any own position the circle is framed, and own beats it later', () {
      final StartCamera s = StartCamera();
      expect(s.membersToFit(<Member>[_m('a', far, at: _now)], now: _now), <LatLng>[far]);
      expect(s.placedBy, StartSource.members);
      expect(s.membersToFit(<Member>[_m('a', home, at: _now)], now: _now), isNull,
          reason: 'framed once, never re-fitted on every roster');
      expect(s.offerOwn(home, fresh: false), isTrue);
    });

    test('nothing moves the camera after the user took it', () {
      final StartCamera s = StartCamera()..takeOver();
      expect(s.offerOwn(home, fresh: false), isFalse);
      expect(s.offerOwn(home, fresh: true), isFalse);
      expect(s.membersToFit(<Member>[_m('a', far, at: _now)], now: _now), isNull);
    });

    test('a pan after the start placement blocks the fresh fix too', () {
      final StartCamera s = StartCamera();
      expect(s.offerOwn(home, fresh: false), isTrue);
      s.takeOver();
      expect(s.offerOwn(far, fresh: true), isFalse);
    });
  });

  group('a newer own position replaces an older one', () {
    DateTime ago(Duration d) => _now.subtract(d);
    const Duration h = Duration(hours: 1), m = Duration(minutes: 1);

    test('a newer remembered position moves the camera, an older one never does', () {
      final StartCamera s = StartCamera();
      expect(s.offerOwn(far, fresh: false, at: ago(h * 9), now: _now), isTrue);
      expect(s.offerOwn(home, fresh: false, at: ago(h * 10), now: _now), isFalse);
      expect(s.offerOwn(home, fresh: false, now: _now), isFalse, reason: 'no time: not known to be newer');
      expect(s.offerOwn(home, fresh: false, at: ago(h), now: _now), isTrue);
      expect(s.offerOwn(far, fresh: false, at: ago(h * 2), now: _now), isFalse);
    });

    test('a fresh fix older than the roster position does not move it back', () {
      final StartCamera s = StartCamera();
      expect(s.offerOwn(home, fresh: false, at: ago(m), now: _now), isTrue);
      expect(s.offerOwn(far, fresh: true, at: ago(h), now: _now), isFalse);
      expect(s.offerOwn(far, fresh: true, at: _now, now: _now), isTrue);
    });

    test('live reports do not drag the map along once the position is recent', () {
      final StartCamera s = StartCamera();
      expect(s.offerOwn(home, fresh: false, at: ago(m), now: _now), isTrue);
      expect(s.offerOwn(far, fresh: false, at: _now, now: _now), isFalse);
    });

    test('nothing newer moves it after the user took the camera', () {
      final StartCamera s = StartCamera();
      expect(s.offerOwn(far, fresh: false, at: ago(h * 9), now: _now), isTrue);
      s.takeOver();
      expect(s.offerOwn(home, fresh: false, at: ago(h), now: _now), isFalse);
      expect(s.offerOwn(home, fresh: true, at: _now, now: _now), isFalse);
    });

    test('a time from the future does not outrank every later fix', () {
      final StartCamera s = StartCamera();
      expect(s.offerOwn(far, fresh: false, at: _now.add(h), now: _now), isTrue);
      expect(s.offerOwn(home, fresh: true, at: _now.add(m), now: _now.add(m)), isTrue);
    });
  });

  group('a clock that was ahead once', () {
    const Duration h = Duration(hours: 1), s5 = Duration(seconds: 5);

    test('does not hold back a fresh fix, on opening, after locate or on coming back', () {
      final StartCamera open = StartCamera()..offerOwn(far, fresh: false, at: _now.add(h), now: _now);
      expect(open.offerOwn(home, fresh: true, at: _now.subtract(s5), now: _now), isTrue);

      final StartCamera back = StartCamera()
        ..takeOver()
        ..centredOnOwn(at: _now.add(h), now: _now);
      final DateTime later = _now.add(const Duration(minutes: 10));
      expect(back.armRecentre(const Duration(minutes: 9), now: later), isTrue);
      expect(back.offerOwn(home, fresh: true, at: later, now: later), isTrue);
    });

    test('a stored time ahead of the clock counts as unknown and is replaced', () async {
      final DateTime real = DateTime.now();
      SharedPreferences.setMockInitialValues(<String, Object>{
        'map.own_last_fix.v1': '40.0,-74.0,${real.add(h).millisecondsSinceEpoch}',
      });
      OwnPositionCache.debugReset();
      await OwnPositionCache.load();
      expect(OwnPositionCache.value, far);
      expect(OwnPositionCache.takenAt, isNull);
      await OwnPositionCache.save(home, at: real.subtract(s5));
      expect(OwnPositionCache.value, home);
      OwnPositionCache.debugReset();
    });
  });

  group('one re-centre after coming back', () {
    const Duration away = Duration(minutes: 30);
    StartCamera onOwn() => StartCamera()
      ..offerOwn(far, fresh: true, at: _now.subtract(away), now: _now.subtract(away));

    test('a fresh fix re-centres once', () {
      final StartCamera s = onOwn();
      expect(s.offerOwn(home, fresh: true, at: _now, now: _now), isFalse, reason: 'not armed');
      expect(s.armRecentre(away, now: _now), isTrue);
      expect(s.offerOwn(home, fresh: true, at: _now, now: _now), isTrue);
      final DateTime later = _now.add(const Duration(seconds: 5));
      expect(s.offerOwn(far, fresh: true, at: later, now: later), isFalse);
    });

    test('short absences, a moved map and a selected person leave it alone', () {
      expect(onOwn().armRecentre(const Duration(seconds: 40), now: _now), isFalse);
      final StartCamera moved = onOwn()..takeOver();
      expect(moved.armRecentre(away, now: _now), isFalse);
      expect(moved.offerOwn(home, fresh: true, at: _now, now: _now), isFalse);
      expect(StartCamera().armRecentre(away, now: _now), isFalse);
    });

    test('touching the map after coming back cancels it', () {
      final StartCamera s = onOwn()..armRecentre(away, now: _now);
      s.takeOver();
      expect(s.offerOwn(home, fresh: true, at: _now, now: _now), isFalse);
      expect(s.recentreWithoutFix(), isNull);
    });

    test('the locate button counts as being on your own position', () {
      final StartCamera s = onOwn()
        ..takeOver()
        ..centredOnOwn(at: _now.subtract(away));
      expect(s.armRecentre(away, now: _now), isTrue);
      expect(s.offerOwn(home, fresh: true, at: _now, now: _now), isTrue);
    });

    test('without a quick fix the newest known position is used, never an older one', () {
      final StartCamera s = onOwn()..armRecentre(away, now: _now);
      const LatLng mid = LatLng(52.3, 4.8);
      final DateTime t20 = _now.subtract(const Duration(minutes: 20));
      final DateTime t10 = _now.subtract(const Duration(minutes: 10));
      expect(s.offerOwn(home, fresh: false, at: t10, now: _now), isFalse, reason: 'waits for the fix');
      expect(s.offerOwn(mid, fresh: false, at: t20, now: _now), isFalse);
      expect(s.offerOwn(mid, fresh: false, at: _now.subtract(away * 2), now: _now), isFalse);
      expect(s.recentreWithoutFix(), home);
      expect(s.offerOwn(mid, fresh: true, at: _now, now: _now), isFalse, reason: 'one only');
    });

    test('a roster that arrives after the wait still re-centres; a minute later nothing does', () {
      final DateTime t10 = _now.subtract(const Duration(minutes: 10));
      final StartCamera s = onOwn()..armRecentre(away, now: _now);
      expect(s.recentreWithoutFix(), isNull);
      expect(s.offerOwn(home, fresh: false, at: t10, now: _now), isTrue);

      final StartCamera late = onOwn()..armRecentre(away, now: _now);
      final DateTime after = _now.add(const Duration(minutes: 2));
      expect(late.offerOwn(home, fresh: true, at: after, now: after), isFalse);
    });
  });

  group('fit points never include stale or phantom positions', () {
    test('days-old, 0,0, out-of-range and missing points are skipped', () {
      final List<LatLng> pts = StartCamera.fitPoints(<Member>[
        _m('fresh', home, at: _now.subtract(const Duration(hours: 2))),
        _m('old', far, at: _now.subtract(const Duration(days: 3))),
        _m('null-island', const LatLng(0, 0), at: _now),
        _m('none', null),
        _m('no-time', const LatLng(51.5, -0.1)),
      ], now: _now);
      expect(pts, <LatLng>[home, const LatLng(51.5, -0.1)]);
    });

    test('only stale members: the camera stays where it is', () {
      final StartCamera s = StartCamera();
      expect(
          s.membersToFit(<Member>[_m('old', far, at: _now.subtract(const Duration(days: 9)))], now: _now),
          isNull);
      expect(s.placedBy, StartSource.none);
    });
  });

  group('OwnPositionCache', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      OwnPositionCache.debugReset();
    });

    test('survives a cold start (written, then loaded by a fresh process)', () async {
      await OwnPositionCache.save(home, now: _now);
      OwnPositionCache.debugReset();
      expect(OwnPositionCache.value, isNull);
      await OwnPositionCache.load();
      expect(OwnPositionCache.value!.latitude, closeTo(home.latitude, 1e-9));
      expect(OwnPositionCache.value!.longitude, closeTo(home.longitude, 1e-9));
    });

    test('keeps when the position was taken, and never a time from the future', () async {
      final DateTime at = _now.subtract(const Duration(hours: 9));
      await OwnPositionCache.save(home, at: at, now: _now);
      OwnPositionCache.debugReset();
      expect(OwnPositionCache.takenAt, isNull);
      await OwnPositionCache.load();
      expect(OwnPositionCache.takenAt, at);
      await OwnPositionCache.save(far, at: _now.add(const Duration(hours: 5)), now: _now);
      expect(OwnPositionCache.takenAt, _now);
    });

    test('rejects phantom points and is cleared on sign-out', () async {
      await OwnPositionCache.save(const LatLng(0, 0), now: _now);
      expect(OwnPositionCache.value, isNull);
      await OwnPositionCache.save(home, now: _now);
      await OwnPositionCache.clear();
      OwnPositionCache.debugReset();
      await OwnPositionCache.load();
      expect(OwnPositionCache.value, isNull);
    });

    test('an older report never replaces a newer fix', () async {
      await OwnPositionCache.save(home, now: _now);
      await OwnPositionCache.save(far, at: _now.subtract(const Duration(hours: 3)));
      expect(OwnPositionCache.value, home);
    });

    test('a small move within minutes is not rewritten; a real move is', () async {
      await OwnPositionCache.save(home, now: _now);
      await OwnPositionCache.save(const LatLng(52.3701, 4.8901), now: _now.add(const Duration(minutes: 1)));
      expect(OwnPositionCache.value, home);
      await OwnPositionCache.save(far, now: _now.add(const Duration(minutes: 2)));
      expect(OwnPositionCache.value, far);
    });
  });
}
