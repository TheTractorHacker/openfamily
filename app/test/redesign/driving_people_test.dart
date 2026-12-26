import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/models/member.dart';
import 'package:latlong2/latlong.dart';
import 'package:openfamily/models/trip.dart';
import 'package:openfamily/models/trip_report.dart';
import 'package:openfamily/screens/driving_detection_screen.dart';
import 'package:openfamily/screens/driving_report_screen.dart';
import 'package:openfamily/screens/family_driving_report_screen.dart';
import 'package:openfamily/screens/trip_detail_screen.dart';
import 'package:openfamily/screens/trips_screen.dart';
import 'package:openfamily/screens/weekly_summary_screen.dart';
import 'package:openfamily/services/offline/offline_cache.dart' show Cached;
import 'package:openfamily/services/platform_features.dart';
import 'package:openfamily/services/speed_units.dart';
import 'package:openfamily/services/trip_report_service.dart';
import 'package:openfamily/services/trips_service.dart';
import 'package:openfamily/services/weekly_summary_service.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';

/// Pictures of the Driving, Trips, Day, People and Places screens with the mockups' own example
/// data, to lay next to the reference images. Skipped without an output directory (see
/// harness.dart); never commit the PNGs.

const double _mi = 1609.344;
const double _mph = 1 / 2.2369362920544;

const Member alex = Member(
  id: 'alex',
  name: 'Alex',
  position: null,
  batteryPercent: 82,
  status: MemberStatus.normal,
  address: '',
  isSelf: true,
);
const Member sam = Member(
  id: 'sam',
  name: 'Sam',
  position: null,
  batteryPercent: 64,
  status: MemberStatus.normal,
  address: '',
  avatarColor: Color(0xFF7DD3FC),
);
const Member jordan = Member(
  id: 'jordan',
  name: 'Jordan',
  position: null,
  batteryPercent: 41,
  status: MemberStatus.normal,
  address: '',
  avatarColor: Color(0xFFF9A8D4),
);

/// Sunday of the mockups' week, Dec 21 to 27.
final DateTime now = DateTime(2026, 12, 27, 15);

class _ReportApi implements TripReportApi, CachedTripReportApi {
  _ReportApi(this.json, {this.savedAt});
  final Map<String, dynamic> json;
  final DateTime? savedAt;

  @override
  Future<TripReport> report({required DateTime start, String period = 'week', String? circleId}) async =>
      TripReport.fromJson(json);

  @override
  Future<Cached<TripReport>> reportCached({required DateTime start, String period = 'week', String? circleId}) async =>
      Cached<TripReport>(TripReport.fromJson(json), fromCache: savedAt != null, savedAt: savedAt);

  @override
  Future<List<TripEvent>> tripEvents(String tripId) async => const <TripEvent>[];
}

class _Tiles extends TileProvider {
  // A plain dark tile, like the empty map of the mockups.
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) => MemoryImage(TileProvider.transparentImage);
}

class _TripsApi implements TripsApi {
  _TripsApi({this.trips = const <Trip>[], this.detail, this.report});
  final List<Trip> trips;
  final TripDetail? detail;
  final TripSummary? report;

  @override
  Future<List<Trip>> listTrips({required String userId, required DateTime from, required DateTime to}) async => trips;
  @override
  Future<TripDetail> getTrip(String id) async => detail!;
  @override
  Future<TripSummary> summary({
    required String userId,
    required String period,
    DateTime? date,
    double? speedThresholdMps,
  }) async =>
      report!;
  @override
  Future<int> compute({required DateTime from, required DateTime to}) async => 0;
  @override
  Future<String?> currentUserId() async => 'alex';
  @override
  Future<void> setPassenger(String tripId, bool passenger) async {}
  @override
  Future<void> setEventDismissed(String eventId, bool dismissed) async {}
}

Trip _trip(String id, DateTime at, int minutes, double miles, double top, double avg, {TripMode mode = TripMode.driving}) =>
    Trip(
      id: id,
      userId: 'alex',
      startedAt: at,
      endedAt: at.add(Duration(minutes: minutes)),
      durationS: minutes * 60,
      distanceM: miles * _mi,
      maxSpeedMps: top * _mph,
      avgSpeedMps: avg * _mph,
      mode: mode,
      speedSource: 'device_gps',
      start: const LatLng(40.00, -74.10),
      end: const LatLng(40.08, -74.00),
    );

final List<Trip> _trips = <Trip>[
  _trip('t1', DateTime(2026, 12, 26, 13, 40), 22, 9.1, 52, 25),
  _trip('t2', DateTime(2026, 12, 26, 12, 5), 9, 0.4, 4, 3, mode: TripMode.walking),
  _trip('t3', DateTime(2026, 12, 25, 17, 5), 31, 14.6, 68, 28),
  _trip('t4', DateTime(2026, 12, 25, 8, 41), 22, 8.4, 48, 23),
];

TripStop _stop(DateTime from, DateTime to) => TripStop(
      arrivedAt: from,
      departedAt: to,
      durationS: to.difference(from).inSeconds.toDouble(),
      position: const LatLng(39.997, -74.09),
    );

TripSummary _summary() => TripSummary(
      from: DateTime(2026, 12, 21),
      to: DateTime(2026, 12, 28),
      tripCount: 8,
      totalDistanceM: 61 * _mi,
      driving: const DrivingStats(
        tripCount: 5,
        distanceM: 61 * _mi,
        driveTimeS: 7800,
        maxSpeedMps: 68 * _mph,
        avgSpeedMps: 28 * _mph,
        speedEvents: 0,
      ),
      speedThresholdMps: 70 * _mph,
      stops: <TripStop>[
        _stop(DateTime(2026, 12, 25, 9, 3), DateTime(2026, 12, 25, 12, 5)),
        _stop(DateTime(2026, 12, 25, 14), DateTime(2026, 12, 25, 17, 5)),
        _stop(DateTime(2026, 12, 25, 17, 36), DateTime(2026, 12, 25, 18, 10)),
        _stop(DateTime(2026, 12, 26, 10, 15), DateTime(2026, 12, 26, 10, 40)),
      ],
    );

class _Weekly implements WeeklySummaryApi {
  @override
  Future<WeeklySummary> load() async => WeeklySummary(members: <WeeklyMember>[
        _week(alex, 92, (61, 5, 130, 68, 0, 0, 1), (74, 7, 165, 64, 1, 0, 1)),
        _week(sam, 89, (81, 6, 172, 66, 0, 0, 1), (90, 8, 200, 70, 0, 1, 3)),
        _week(jordan, 100, (0, 0, 0, 0, 0, 0, 0), (6, 1, 18, 34, 0, 0, 0)),
      ]);
}

typedef _W = (double miles, int drives, int minutes, double top, int brake, int accel, int speeding);

WeeklyMember _week(Member m, int score, _W now, _W before) {
  WeekStat stat(_W w, int? score) => WeekStat(
        drives: w.$2,
        distanceM: w.$1 * _mi,
        durationS: w.$3 * 60,
        topSpeedMps: w.$4 * _mph,
        hardBrake: w.$5,
        rapidAccel: w.$6,
        speeding: w.$7,
        phoneUse: null,
        score: score,
      );
  return WeeklyMember(userId: m.id, name: m.name, current: stat(now, score), previous: stat(before, null));
}

Map<String, dynamic> _events(int speeding) =>
    <String, dynamic>{'speeding': speeding, 'hard_brake': 0, 'rapid_accel': 0, 'phone_use': null};

Map<String, dynamic> _member(Member m, int drives, double miles, double? top, int speeding) => <String, dynamic>{
      'user_id': m.id,
      'name': m.name,
      'drives': drives,
      'distance_m': miles * _mi,
      'top_speed_mps': top == null ? null : top * _mph,
      'events': _events(speeding),
      'previous_events': _events(speeding),
    };

Map<String, dynamic> _drive(String id, Member m, DateTime at, double miles, int minutes, double top, int speeding) =>
    <String, dynamic>{
      'id': id,
      'user_id': m.id,
      'name': m.name,
      'started_at': at.toIso8601String(),
      'ended_at': at.add(Duration(minutes: minutes)).toIso8601String(),
      'distance_m': miles * _mi,
      'duration_s': minutes * 60,
      'max_speed_mps': top * _mph,
      'mode': 'driving',
      'event_counts': _events(speeding),
    };

Map<String, dynamic> _report({bool empty = false}) => <String, dynamic>{
      'period': 'week',
      'start': '2026-12-21',
      'end': '2026-12-27',
      'prev_start': '2026-12-14',
      'prev_end': '2026-12-20',
      'totals': <String, dynamic>{
        'drives': empty ? 0 : 11,
        'distance_m': empty ? 0 : 142 * _mi,
        'top_speed_mps': empty ? null : 68 * _mph,
        'top_speed_user_id': empty ? null : 'sam',
        'events': _events(empty ? 0 : 2),
      },
      'previous_totals': <String, dynamic>{
        'drives': 12,
        'distance_m': 150 * _mi,
        'top_speed_mps': 70 * _mph,
        'top_speed_user_id': 'sam',
        'events': _events(3),
      },
      'members': empty
          ? <Object>[]
          : <Object>[
              _member(alex, 5, 61, 68, 1),
              _member(sam, 6, 81, 66, 1),
              _member(jordan, 0, 0, null, 0),
            ],
      'days': <Object>[
        for (final (int i, int miles) in <int>[24, 31, 18, 42, 27, 0, 0].indexed)
          <String, dynamic>{
            'date': '2026-12-${21 + i}',
            'drives': empty || miles == 0 ? 0 : 2,
            'distance_m': empty ? 0 : miles * _mi,
            'top_speed_mps': 0,
          },
      ],
      'sensor_members': <String>['alex'],
      'phone_use_members': <String>[],
      'recent_trips': empty
          ? <Object>[]
          : <Object>[
              _drive('t1', alex, DateTime(2026, 12, 27, 13, 40), 9.1, 22, 52, 0),
              _drive('t2', sam, DateTime(2026, 12, 27, 8, 38), 8.4, 22, 48, 0),
              _drive('t3', alex, DateTime(2026, 12, 26, 17, 5), 14.6, 31, 68, 1),
            ],
      'thresholds': <String, dynamic>{
        'speeding_mps': 65 * _mph,
        'speeding_seconds': 30,
        'hard_brake_mps2': 3.5,
        'rapid_accel_mps2': 3.5,
      },
      'estimated': true,
    };

/// A root tab with the app's own tab bar under it.
Widget _tab(Widget screen) => Scaffold(
      body: screen,
      bottomNavigationBar: DsTabBar(
        tabs: const <DsTab>[
          DsTab(icon: OrbIcons.pin, label: 'Map'),
          DsTab(icon: OrbIcons.car, label: 'Driving'),
          DsTab(icon: OrbIcons.shield, label: 'Safety'),
          DsTab(icon: OrbIcons.people, label: 'Circle'),
        ],
        selectedIndex: 1,
        onSelected: (_) {},
      ),
    );

Widget _driving({bool empty = false, DateTime? savedAt, bool sharing = true, bool detection = true, bool live = false}) =>
    _tab(
      FamilyDrivingReportScreen(
        members: ValueNotifier<List<Member>>(<Member>[
          alex,
          sam,
          if (live) jordan.copyWith(movement: MovementType.car, speedMps: 32 * _mph) else jordan,
        ]),
        userId: ValueNotifier<String?>('alex'),
        api: _ReportApi(_report(empty: empty), savedAt: savedAt),
        clock: () => now,
        sharing: ValueNotifier<bool>(sharing),
        detectionLoader: () async => detection,
      ),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{'driving_detection_disclosure_seen': true});
    UnitPreferenceService.units.value = UnitSystem.imperial;
  });

  shotTest('Driving', (WidgetTester t) => shoot(t, 'Driving', _driving(live: true), height: 1600, pushed: false));

  shotTest('Driving2', (WidgetTester t) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // Two pictures: the disclosure needs detection on, the last notice needs it off.
    await shoot(
      t,
      'Driving2',
      _driving(empty: true, savedAt: now.subtract(const Duration(hours: 2)), sharing: false),
      height: 1140,
      pushed: false,
    );
  });
  shotTest('Driving2b', (WidgetTester t) async {
    await shoot(
      t,
      'Driving2b',
      _driving(empty: true, savedAt: now.subtract(const Duration(hours: 2)), sharing: false, detection: false),
      height: 1140,
      pushed: false,
    );
  });

  shotTest(
    'DrivingEvent',
    (WidgetTester t) => shoot(t, 'DrivingEvent', _driving(), pushed: false, before: (WidgetTester t) async {
      await t.tap(find.text('Speeding'));
    }),
  );
  shotTest(
    'DrivingEvent2',
    (WidgetTester t) => shoot(t, 'DrivingEvent2', _driving(), pushed: false, before: (WidgetTester t) async {
      await t.tap(find.text('Phone use'));
    }),
  );

  shotTest(
    'DrivingDetection',
    (WidgetTester t) => shoot(t, 'DrivingDetection', const DrivingDetectionScreen(), height: 1468),
  );
  shotTest('DrivingDetection2', (WidgetTester t) async {
    PlatformFeatures.debugPlatform = TargetPlatform.iOS;
    addTearDown(() => PlatformFeatures.debugPlatform = null);
    await shoot(t, 'DrivingDetection2', const DrivingDetectionScreen());
  });
  shotTest(
    'WeeklySummary',
    (WidgetTester t) => shoot(
      t,
      'WeeklySummary',
      WeeklySummaryScreen(api: _Weekly(), selfId: 'alex', members: const <Member>[alex, sam, jordan]),
      height: 963,
    ),
  );
  shotTest(
    'Trips',
    (WidgetTester t) => shoot(t, 'Trips', TripsScreen(member: alex, api: _TripsApi(trips: _trips)), height: 870),
  );
  shotTest(
    'DrivingReport',
    (WidgetTester t) => shoot(
      t,
      'DrivingReport',
      DrivingReportScreen(member: alex, api: _TripsApi(report: _summary())),
      height: 884,
      before: (WidgetTester t) => t.tap(find.text('Week')),
    ),
  );
  shotTest(
    'TripDetail',
    (WidgetTester t) => shoot(
      t,
      'TripDetail',
      TripDetailScreen(
        trip: _trips[2],
        tileProvider: _Tiles(),
        api: _TripsApi(
          report: _summary(),
          detail: TripDetail(
            trip: _trips[2],
            route: <TripRoutePoint>[
              for (final (double lat, double lon) in const <(double, double)>[
                (40.000, -74.100),
                (40.004, -74.082),
                (40.018, -74.068),
                (40.032, -74.055),
                (40.038, -74.045),
                (40.050, -74.030),
                (40.066, -74.015),
                (40.080, -74.000),
              ])
                TripRoutePoint(position: LatLng(lat, lon), ts: DateTime(2026, 12, 25, 17, 5)),
            ],
            events: <TripEvent>[
              TripEvent(
                id: 'e1',
                kind: DrivingEventKind.speeding,
                startedAt: DateTime(2026, 12, 25, 17, 14),
                magnitude: 68 * _mph,
                position: const LatLng(40.028, -74.060),
              ),
              TripEvent(
                id: 'e2',
                kind: DrivingEventKind.phoneUse,
                startedAt: DateTime(2026, 12, 25, 17, 27),
                magnitude: 14,
                maxSpeedMps: 45 * _mph,
                confidence: 0.3,
                activity: 'screen',
                position: const LatLng(40.052, -74.028),
              ),
            ],
          ),
        ),
      ),
      height: 1060,
    ),
  );
}
