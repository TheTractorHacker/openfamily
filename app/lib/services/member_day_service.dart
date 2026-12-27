import '../models/member.dart';
import '../models/trip.dart';
import '../models/trip_report.dart';
import 'api_client.dart';
import 'history_service.dart';
import 'trips_service.dart';

/// One of a member's trips today, with the extras the detail timeline shows.
class DayTrip {
  const DayTrip({
    required this.trip,
    this.route = const <TripRoutePoint>[],
    this.events = const <TripEvent>[],
    this.detailLoaded = false,
    this.fromName,
    this.toName,
  });

  final Trip trip;
  final List<TripRoutePoint> route;
  final List<TripEvent> events;

  /// False when the per-trip detail call failed (events then unknown).
  final bool detailLoaded;
  final String? fromName;
  final String? toName;

  int countOf(DrivingEventKind k) =>
      events.where((TripEvent e) => e.kind == k).length;

  DayTrip copyWith({String? fromName, String? toName}) => DayTrip(
        trip: trip,
        route: route,
        events: events,
        detailLoaded: detailLoaded,
        fromName: fromName ?? this.fromName,
        toName: toName ?? this.toName,
      );
}

/// Everything the member detail "Today" timeline needs, newest trip first.
class MemberDay {
  const MemberDay({
    this.trips = const <DayTrip>[],
    this.places = const <HistoryVisit>[],
    this.tripsError,
    this.placesError,
  });

  final List<DayTrip> trips;

  /// Saved places visited today, oldest first (empty when history failed).
  final List<HistoryVisit> places;

  /// Why one half of the day is missing; the other half is still good.
  final Object? tripsError;
  final Object? placesError;
}

/// True when the server refused to show the person's day (they are not sharing with the viewer), as opposed to a
/// request that failed. Trying again cannot help.
bool isDayRefusal(Object? e) => switch (e) {
      ApiException(:final int status) => status == 403 || status == 404,
      TripsException(:final TripsFailure kind) => kind == TripsFailure.forbidden || kind == TripsFailure.notFound,
      _ => false,
    };

typedef MemberDayLoader = Future<MemberDay> Function(Member member, DateTime now);

const Duration _nameWindow = Duration(minutes: 20);

/// Names each trip's start / end from the member's place visits: the place
/// they left around the trip start and the one they reached around its end.
List<DayTrip> nameTripEndpoints(List<DayTrip> trips, List<HistoryVisit> visits) {
  final List<HistoryVisit> places =
      visits.where((HistoryVisit v) => v.isPlace).toList();
  String? nearest(DateTime at, DateTime Function(HistoryVisit) key) {
    HistoryVisit? best;
    Duration? bestGap;
    for (final HistoryVisit v in places) {
      final Duration gap = key(v).difference(at).abs();
      if (gap <= _nameWindow && (bestGap == null || gap < bestGap)) {
        best = v;
        bestGap = gap;
      }
    }
    return best?.placeName;
  }

  return <DayTrip>[
    for (final DayTrip d in trips)
      d.copyWith(
        fromName: nearest(d.trip.startedAt, (HistoryVisit v) => v.departedAt),
        toName: nearest(d.trip.endedAt, (HistoryVisit v) => v.arrivedAt),
      ),
  ];
}

/// Default loader: today's trips (+ route and events per trip) and place visits
/// for naming. A failed trip list or history leaves the other half in place and is named in the result; only when
/// both failed does this throw.
Future<MemberDay> loadMemberDay(
  Member member,
  DateTime now, {
  TripsApi? api,
  Future<MemberHistory> Function({
    required String memberId,
    required DateTime day,
  })? history,
}) async {
  final TripsApi trips = api ?? TripsService.instance;
  final DateTime start = DateTime(now.year, now.month, now.day);
  Object? placesError;
  Object? tripsError;
  final Future<MemberHistory?> visitsF =
      (history ?? HistoryService.fetchDay)(memberId: member.id, day: now)
          .then<MemberHistory?>((MemberHistory h) => h)
          .catchError((Object e) {
    placesError = e;
    return null;
  });
  List<Trip> list = const <Trip>[];
  try {
    list = await trips.listTrips(userId: member.id, from: start, to: now);
  } catch (e) {
    tripsError = e;
  }
  final List<Trip> sorted = List<Trip>.of(list)
    ..sort((Trip a, Trip b) => b.startedAt.compareTo(a.startedAt));
  final List<DayTrip> detailed = await Future.wait(
    sorted.map((Trip t) async {
      try {
        final TripDetail d = await trips.getTrip(t.id);
        return DayTrip(
            trip: t, route: d.route, events: d.events, detailLoaded: true);
      } catch (_) {
        return DayTrip(trip: t);
      }
    }),
  );
  final MemberHistory? h = await visitsF;
  final Object? noPlaces = placesError;
  final Object? noTrips = tripsError;
  if (noPlaces != null && noTrips != null) {
    // The history answer decides whether the person shares; a trips refusal alone does not.
    throw isDayRefusal(noTrips) || isDayRefusal(noPlaces) ? noPlaces : noTrips;
  }
  return MemberDay(
    trips: h == null ? detailed : nameTripEndpoints(detailed, h.visits),
    places: h == null
        ? const <HistoryVisit>[]
        : (h.visits.where((HistoryVisit v) => v.isPlace).toList()
          ..sort((HistoryVisit a, HistoryVisit b) =>
              a.arrivedAt.compareTo(b.arrivedAt))),
    tripsError: noTrips,
    placesError: noPlaces,
  );
}
