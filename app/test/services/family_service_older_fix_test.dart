// A location frame whose fix is older than the one shown must not move the pin
// back; what it proves about liveness still counts.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/services/family_service.dart';
import 'package:openfamily/services/member_mapper.dart';

DateTime _ago(Duration d) => DateTime.now().toUtc().subtract(d);
const Duration _m = Duration(minutes: 1);

Map<String, dynamic> _frame(double lat, {DateTime? ts, DateTime? heard, String? circle, Map<String, dynamic>? more}) =>
    <String, dynamic>{
      'type': 'location',
      'user_id': 'a',
      'lat': lat,
      'lon': 2.0,
      if (ts != null) 'ts': ts.toIso8601String(),
      if (heard != null) 'last_seen_at': heard.toIso8601String(),
      if (circle != null) 'circle_id': circle,
      ...?more,
    };

Member _driving({Duration age = const Duration(minutes: 1)}) => memberFromJson(<String, dynamic>{
      'id': 'a',
      'name': 'Ann',
      'lat': 10.0,
      'lon': 2.0,
      'ts': _ago(age).toIso8601String(),
      'speed_mps': 20.0,
      'heading_deg': 90.0,
      'accuracy_meters': 5.0,
      'battery_pct': 60,
      'motion_state': 'driving',
    });

void main() {
  group('memberFromLocationUpdate', () {
    test('an older fix keeps position, speed, heading, accuracy, movement and address', () {
      final Member now = _driving();
      final DateTime heard = _ago(Duration.zero);
      final Member next = memberFromLocationUpdate(
          now,
          _frame(50, ts: _ago(_m * 30), heard: heard, more: <String, dynamic>{
            'speed_mps': 0.0,
            'heading_deg': 10.0,
            'accuracy_meters': 300.0,
            'battery_pct': 5,
            'motion_state': 'still',
          }));
      expect(next.position, now.position);
      expect(next.speedMps, 20);
      expect(next.headingDeg, 90);
      expect(next.accuracyMeters, 5);
      expect(next.movement, MovementType.car);
      expect(next.address, now.address);
      expect(next.batteryPercent, 60);
      expect(next.fixTime, now.fixTime);
      expect(next.lastSeen, heard, reason: 'the phone was heard from');
    });

    test('an older fix without news changes nothing, so last seen never goes back', () {
      final Member now = _driving();
      expect(identical(memberFromLocationUpdate(now, _frame(50, ts: _ago(_m * 30))), now), isTrue);
      expect(
          identical(
              memberFromLocationUpdate(now, _frame(50, ts: _ago(_m * 30), heard: _ago(_m * 20))), now),
          isTrue);
    });

    test('a silent member comes back to life at the same place', () {
      final Member silent = refreshStaleness(_driving(age: const Duration(hours: 2)));
      expect(silent.status, MemberStatus.stopped);
      final Member next = memberFromLocationUpdate(
          silent, _frame(50, ts: _ago(const Duration(hours: 3)), heard: _ago(Duration.zero)));
      expect(next.position!.latitude, 10);
      expect(next.status, MemberStatus.normal);
      expect(isStaleAddress(next.address), isFalse);
    });

    test('newer, equal and untimed fixes apply, and so does a first position', () {
      final Member now = _driving();
      expect(memberFromLocationUpdate(now, _frame(50, ts: _ago(Duration.zero))).position!.latitude, 50);
      expect(memberFromLocationUpdate(now, _frame(50, ts: now.fixTime)).position!.latitude, 50);
      expect(memberFromLocationUpdate(now, _frame(50)).position!.latitude, 50);
      final Member none = memberFromJson(
          <String, dynamic>{'id': 'a', 'name': 'Ann', 'ts': _ago(_m).toIso8601String()});
      expect(memberFromLocationUpdate(none, _frame(50, ts: _ago(_m * 30))).position!.latitude, 50);
    });

    test('a fix from a device whose clock runs ahead does not block the others', () {
      final Member ahead = _driving(age: -_m * 60);
      final Member next =
          memberFromLocationUpdate(ahead, _frame(50, ts: _ago(Duration.zero), heard: _ago(Duration.zero)));
      expect(next.position!.latitude, 50);
    });
  });

  group('FamilyService', () {
    FamilyService service(String scope, {DateTime? ts}) => FamilyService()
      ..scopeTo(scope)
      ..debugHandleFrame(jsonEncode(<String, dynamic>{
        'type': 'members',
        'circle_id': scope,
        'members': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'a',
            'name': 'Ann',
            if (ts != null) ...<String, dynamic>{'lat': 10.0, 'lon': 2.0, 'ts': ts.toIso8601String()},
          },
        ],
      }));

    testWidgets('a replayed remembered position of another circle does not move the pin back', (tester) async {
      final FamilyService svc = service('all', ts: _ago(_m));
      int ui = 0;
      svc.onMembersChanged = (_) => ui++;
      svc.applySealedLocation(_frame(50, ts: _ago(_m * 60), circle: 'c2'));
      expect(svc.members.single.position!.latitude, 10);
      expect(ui, 0, reason: 'nothing changed, nothing is redrawn');
      svc.applySealedLocation(_frame(50, ts: _ago(Duration.zero), circle: 'c2'));
      expect(svc.members.single.position!.latitude, 50);
      svc.dispose();
    });

    testWidgets('a snapshot without a position and a switch of circle still apply', (tester) async {
      final FamilyService svc = service('c1', ts: _ago(_m));
      svc.debugHandleFrame(jsonEncode(<String, dynamic>{
        'type': 'members',
        'circle_id': 'c1',
        'members': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'a', 'name': 'Ann'},
        ],
      }));
      expect(svc.members.single.position, isNull, reason: 'stopped sharing');
      svc.applySealedLocation(_frame(50, ts: _ago(_m * 60), circle: 'c1'));
      expect(svc.members.single.position!.latitude, 50, reason: 'nothing newer is shown');
      svc.dispose();
    });
  });
}
