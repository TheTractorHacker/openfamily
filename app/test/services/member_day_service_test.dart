import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/models/trip.dart';
import 'package:openfamily/services/api_client.dart';
import 'package:openfamily/services/history_service.dart';
import 'package:openfamily/services/member_day_service.dart';
import 'package:openfamily/services/trips_service.dart';

final DateTime _now = DateTime(2026, 11, 5, 12);

const Member _member = Member(
  id: 'u1',
  name: 'Sam',
  position: LatLng(1, 2),
  status: MemberStatus.normal,
  batteryPercent: 50,
  address: '',
);

final Trip _trip = Trip.fromJson(<String, dynamic>{
  'id': 't1',
  'user_id': 'u1',
  'started_at': _now.subtract(const Duration(hours: 2)).toUtc().toIso8601String(),
  'ended_at': _now.subtract(const Duration(hours: 1)).toUtc().toIso8601String(),
});

class _Trips implements TripsApi {
  _Trips([this.fail]);
  final Object? fail;

  @override
  Future<List<Trip>> listTrips({required String userId, required DateTime from, required DateTime to}) async =>
      fail == null ? <Trip>[_trip] : throw fail!;

  @override
  Future<TripDetail> getTrip(String id) async => throw const TripsException(TripsFailure.offline, 'x');

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<MemberDay> _load({Object? tripsFail, Object? placesFail}) => loadMemberDay(
      _member,
      _now,
      api: _Trips(tripsFail),
      history: ({required String memberId, required DateTime day}) async {
        if (placesFail != null) throw placesFail;
        return MemberHistory(
          userId: memberId,
          from: day,
          to: day,
          trail: const <HistoryTrailPoint>[],
          visits: <HistoryVisit>[
            HistoryVisit(
              arrivedAt: _now.subtract(const Duration(hours: 4)),
              departedAt: _now.subtract(const Duration(hours: 2)),
              position: const LatLng(1, 2),
              placeName: 'Library',
              kind: 'place',
            ),
          ],
        );
      },
    );

void main() {
  test('both answers: trips named from the places, nothing missing', () async {
    final MemberDay d = await _load();
    expect(d.trips.single.fromName, 'Library');
    expect(d.places, hasLength(1));
    expect(d.tripsError, isNull);
    expect(d.placesError, isNull);
  });

  test('a failed trip list keeps the places', () async {
    const TripsException e = TripsException(TripsFailure.offline, 'x');
    final MemberDay d = await _load(tripsFail: e);
    expect(d.places.single.placeName, 'Library');
    expect(d.trips, isEmpty);
    expect(d.tripsError, e);
  });

  test('a failed history keeps the trips', () async {
    const ApiException e = ApiException(500, 'x');
    final MemberDay d = await _load(placesFail: e);
    expect(d.trips.single.trip.id, 't1');
    expect(d.placesError, e);
  });

  test('refused on both sides is reported as a refusal, not as a failed load', () async {
    for (final int status in <int>[403, 404]) {
      await expectLater(
        _load(tripsFail: const TripsException(TripsFailure.forbidden, 'x'), placesFail: ApiException(status, 'x')),
        throwsA(predicate<Object>(isDayRefusal)),
      );
    }
  });

  test('refused trips and a history that failed to load is still a failed load', () async {
    await expectLater(
      _load(tripsFail: const TripsException(TripsFailure.notFound, 'x'), placesFail: const ApiException(500, 'x')),
      throwsA(predicate<Object>((Object e) => !isDayRefusal(e))),
    );
  });

  test('only 403 and 404 are refusals', () {
    expect(isDayRefusal(const ApiException(403, '')), isTrue);
    expect(isDayRefusal(const ApiException(404, '')), isTrue);
    expect(isDayRefusal(const TripsException(TripsFailure.notFound, '')), isTrue);
    expect(isDayRefusal(const ApiException(401, '')), isFalse);
    expect(isDayRefusal(const ApiException(500, '')), isFalse);
    expect(isDayRefusal(const TripsException(TripsFailure.offline, '')), isFalse);
    expect(isDayRefusal(null), isFalse);
  });
}
