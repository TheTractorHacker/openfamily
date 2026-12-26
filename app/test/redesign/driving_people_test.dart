import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/models/member.dart';
import 'package:latlong2/latlong.dart' hide Circle;
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/place.dart';
import 'package:openfamily/models/trip.dart';
import 'package:openfamily/models/trip_report.dart';
import 'package:openfamily/screens/driving_detection_screen.dart';
import 'package:openfamily/screens/driving_report_screen.dart';
import 'package:openfamily/screens/family_driving_report_screen.dart';
import 'package:openfamily/screens/trip_detail_screen.dart';
import 'package:openfamily/screens/trips_screen.dart';
import 'package:openfamily/screens/weekly_summary_screen.dart';
import 'package:openfamily/screens/daily_history_screen.dart';
import 'package:openfamily/screens/day_detail_screen.dart';
import 'package:openfamily/screens/member_edit_screen.dart';
import 'package:openfamily/screens/member_profile_screen.dart';
import 'package:openfamily/screens/member_safety_screen.dart';
import 'package:openfamily/screens/place_alert_rules_screen.dart';
import 'package:openfamily/screens/place_picker_screen.dart';
import 'package:openfamily/screens/places_screen.dart';
import 'package:openfamily/services/e2ee/e2ee_models.dart';
import 'package:openfamily/services/e2ee/e2ee_service.dart';
import 'package:openfamily/services/e2ee/e2ee_trust.dart';
import 'package:openfamily/services/history_service.dart';
import 'package:openfamily/services/member_edit_service.dart';
import 'package:openfamily/services/place_alert_rules_service.dart';
import 'package:openfamily/services/server_features.dart';
import 'package:openfamily/services/offline/offline_cache.dart' show Cached;
import 'package:openfamily/services/platform_features.dart';
import 'package:openfamily/services/speed_units.dart';
import 'package:openfamily/services/trip_report_service.dart';
import 'package:openfamily/services/trips_service.dart';
import 'package:openfamily/services/weekly_summary_service.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart' as harness;

/// Pictures of the Driving, Trips, Day, People and Places screens with the mockups' own example
/// data, to lay next to the reference images (skipped without an output directory, see
/// harness.dart; never commit the PNGs), and checks that each fits small screens and large text.

/// `OF_LIGHT=1` draws the pictures in the light theme.
final bool _light = Platform.environment['OF_LIGHT'] == '1';

/// Set while a screen is drawn as a fit check instead of a picture.
({Size size, double text})? _fit;

/// The picture at the mockup's size, or with [_fit] the same state on that screen, scrolled to
/// its end so that everything is laid out. Overflow fails the test.
Future<void> shoot(
  WidgetTester t,
  String name,
  Widget screen, {
  double height = 844,
  bool pushed = true,
  Future<void> Function(WidgetTester tester)? before,
}) async {
  final ({Size size, double text})? fit = _fit;
  if (fit == null) {
    await harness.shoot(t, name, screen, height: height, pushed: pushed, before: before, dark: !_light);
    return;
  }
  await harness.shoot(
    t,
    '$name-${fit.size.width.round()}-${fit.text}',
    screen,
    width: fit.size.width,
    height: fit.size.height,
    textScale: fit.text,
    padding: const EdgeInsets.only(top: 24, bottom: 24),
    pushed: pushed,
    before: (WidgetTester t) async {
      if (before != null) await before(t);
      await t.pump(const Duration(milliseconds: 400));
      for (int i = 0; i < 6; i++) {
        for (final ScrollableState s in t.stateList<ScrollableState>(find.byType(Scrollable))) {
          if (s.position.axis == Axis.vertical && s.position.maxScrollExtent > 0 && s.widget.restorationId == null) {
            s.position.jumpTo((s.position.pixels + 400).clamp(0, s.position.maxScrollExtent));
          }
        }
        await t.pump(const Duration(milliseconds: 50));
      }
    },
  );
}

/// Scrolls the page until [f] is built and on screen.
Future<void> _reveal(WidgetTester t, Finder f) async {
  final ScrollPosition page = t.stateList<ScrollableState>(find.byType(Scrollable)).first.position;
  while (f.evaluate().isEmpty && page.pixels < page.maxScrollExtent) {
    page.jumpTo((page.pixels + 200).clamp(0, page.maxScrollExtent));
    await t.pump();
  }
  await t.ensureVisible(f);
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.pump(const Duration(milliseconds: 400)); // lets a focused field finish scrolling itself in
  await _reveal(t, f);
  await t.pump();
  await t.tap(f);
}

/// One picture (only with an output directory) and the fit checks, which always run.
void shotTest(String name, Future<void> Function(WidgetTester tester) body) {
  harness.shotTest(name, body);
  for (final ({Size size, double text}) fit in <({Size size, double text})>[
    (size: const Size(360, 740), text: 1),
    (size: const Size(360, 740), text: 1.3),
    (size: const Size(390, 844), text: 1.3),
    (size: const Size(320, 640), text: 2),
  ]) {
    testWidgets('fits: $name at ${fit.size.width.round()} wide, text ${fit.text}', (WidgetTester t) async {
      _fit = fit;
      addTearDown(() => _fit = null);
      await body(t);
      expect(t.takeException(), isNull);
    });
  }
}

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
      position: _at(64, 224),
    );

TripSummary _summary({bool evening = true}) => TripSummary(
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
        if (evening) _stop(DateTime(2026, 12, 25, 17, 36), DateTime(2026, 12, 25, 18, 10)),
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

/// A point of a mockup map (x and y in its own pixels) near a made-up origin.
LatLng _at(double x, double y) => LatLng(40 - y * 0.0001 * 0.766, -100 + x * 0.0001);

DateTime _on26(int h, [int m = 0]) => DateTime(2026, 12, 26, h, m);

HistoryVisit _visit(String name, String kind, String type, DateTime from, DateTime to, LatLng at) => HistoryVisit(
      arrivedAt: from,
      departedAt: to,
      position: at,
      placeName: name,
      kind: kind,
      placeType: type,
    );

MemberHistory _day() => MemberHistory(
      userId: 'sam',
      from: _on26(0),
      to: _on26(24),
      trail: <HistoryTrailPoint>[
        for (final (int i, (double, double) p) in const <(double, double)>[
          (50, 160), (80, 150), (105, 133), (130, 114), (155, 101), (180, 96), (200, 96), //
          (230, 85), (262, 70), (290, 56), (310, 46),
        ].indexed)
          HistoryTrailPoint(position: _at(p.$1, p.$2), ts: _on26(8, 38 + i)),
      ],
      visits: <HistoryVisit>[
        _visit('Home', 'place', 'home', _on26(0), _on26(8, 38), _at(50, 160)),
        _visit('Driving', 'transit', 'driving', _on26(8, 38), _on26(9), _at(180, 96)),
        _visit('Work', 'place', 'work', _on26(9), _on26(12, 5), _at(310, 46)),
        _visit('Stopped', 'stop', '', _on26(12, 5), _on26(12, 17), _at(262, 70)),
        _visit('Work', 'place', 'work', _on26(12, 17), _on26(14, 14), _at(310, 46)),
      ],
    );

MemberHistory _replay() {
  HistoryTrailPoint p(double x, double y, DateTime t, {double? mph}) => HistoryTrailPoint(
        position: _at(x, y),
        ts: t,
        speedMps: mph == null ? null : mph * _mph,
        batteryPct: 61,
      );
  return MemberHistory(
    userId: 'sam',
    from: _on26(0),
    to: _on26(24),
    trail: <HistoryTrailPoint>[
      p(50, 560, _on26(0)),
      p(50, 560, _on26(8, 38)),
      p(75, 510, _on26(8, 40), mph: 30),
      p(95, 455, _on26(8, 42), mph: 34),
      p(125, 415, _on26(8, 44), mph: 34),
      p(160, 400, _on26(8, 46), mph: 36),
      p(210, 365, _on26(8, 48), mph: 36),
      p(250, 310, _on26(8, 50), mph: 38),
      p(262, 262, _on26(8, 51), mph: 38),
      p(300, 215, _on26(8, 54), mph: 38),
      p(326, 180, _on26(12, 5)),
      p(326, 180, _on26(12, 17)),
      p(326, 180, _on26(14, 14)),
    ],
    visits: const <HistoryVisit>[],
  );
}

class _Admin implements MemberEditService {
  @override
  Future<MemberAdminView> loadAdminView(String memberId) async =>
      const MemberAdminView(isAdmin: true, phone: '+1 555 010 0142');
  @override
  Future<MemberEditResult> save(String memberId, {required String name, required String phone}) async =>
      MemberEditResult(name: name, phone: phone);
}

DeviceKey _key(String id, String kind, String short, String by) => DeviceKey(
      deviceId: id,
      userId: 'sam',
      kind: kind,
      edPub: Uint8List(32),
      xPub: Uint8List(32),
      fingerprint: id,
      digits: '',
      short: short,
      registeredByDeviceId: by,
      registeredByPub: Uint8List(32),
      registrationAction: 0,
      registrationSignature: Uint8List(64),
      initial: by == id,
      label: '',
      createdAt: DateTime(2026, 10, 4, 12),
    );

class _Keys implements E2eeService {
  _Keys(this.level);
  final TrustLevel level;

  @override
  final TrustStore trust = TrustStore(MemoryTrustKv());

  @override
  Future<({String number, List<DeviceKey> theirs, TrustAssessment trust})> safetyWith(String userId, {DeviceKey? about}) async => (
        number: '48213 90574 16630 28845 71902 33418 65027 90163 24781 08356 57294 41608',
        theirs: <DeviceKey>[
          _key('d1', 'device', '9F3A 21C4', 'd1'),
          _key('d2', 'recovery', '0B7E 55D2', 'd1'),
        ],
        trust: TrustAssessment(level),
      );

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

const Place _home = Place(
  id: 'p1',
  name: 'Home',
  icon: Icons.home,
  type: 'home',
  address: '24 Maple St',
  position: LatLng(40, -100),
  radiusMeters: 152.4,
  alertsOn: true,
);
const Place _work = Place(
  id: 'p2',
  name: 'Work',
  icon: Icons.work,
  type: 'work',
  address: '500 Cedar Ave',
  position: LatLng(40.02, -100.03),
  radiusMeters: 3218.69,
  alertsOn: true,
);

Member _in(Member m, Place p) => m.copyWith(
      placePresence: PlacePresence(placeId: p.id, placeName: p.name, isAt: true, since: DateTime(2026, 12, 26, 9, 2)),
    );

class _Rules implements PlaceAlertRulesService {
  @override
  Future<List<Place>> places() async => <Place>[_home, _work];
  @override
  Future<Map<String, PlaceAlertMode>> rules(String memberId) async =>
      <String, PlaceAlertMode>{'p2': PlaceAlertMode.arrivals};
  @override
  Future<void> setRule(String memberId, String placeId, PlaceAlertMode mode) async {}
  @override
  Future<QuietHours> quietHours() async => const QuietHours();
  @override
  Future<QuietHours> saveQuietHours(QuietHours q) async => q;
}

Widget _dayDetail() => DayDetailScreen(
      member: sam,
      today: _on26(14, 14),
      tileProvider: _Tiles(),
      loader: (String _, DateTime __) async => _day(),
      canManageLoader: () async => true,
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
      await _tap(t, find.text('Speeding'));
    }),
  );
  shotTest(
    'DrivingEvent2',
    (WidgetTester t) => shoot(t, 'DrivingEvent2', _driving(), pushed: false, before: (WidgetTester t) async {
      await _tap(t, find.text('Phone use'));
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
      before: (WidgetTester t) => _tap(t, find.text('Week')),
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
          report: _summary(evening: false),
          detail: TripDetail(
            trip: _trips[2],
            route: <TripRoutePoint>[
              for (final (double x, double y) in const <(double, double)>[
                (40, 210),
                (66, 203),
                (90, 189),
                (130, 160),
                (170, 140),
                (200, 131),
                (231, 105),
                (270, 77),
                (316, 46),
              ])
                TripRoutePoint(position: _at(x, y), ts: DateTime(2026, 12, 25, 17, 5)),
            ],
            events: <TripEvent>[
              TripEvent(
                id: 'e1',
                kind: DrivingEventKind.speeding,
                startedAt: DateTime(2026, 12, 25, 17, 14),
                magnitude: 68 * _mph,
                position: _at(130, 166),
              ),
              TripEvent(
                id: 'e2',
                kind: DrivingEventKind.phoneUse,
                startedAt: DateTime(2026, 12, 25, 17, 27),
                magnitude: 14,
                maxSpeedMps: 45 * _mph,
                confidence: 0.3,
                activity: 'screen',
                position: _at(231, 103),
              ),
            ],
          ),
        ),
      ),
      height: 1060,
    ),
  );

  shotTest('DayDetail', (WidgetTester t) => shoot(t, 'DayDetail', _dayDetail()));
  shotTest(
    'DayDetail2',
    (WidgetTester t) => shoot(t, 'DayDetail2', _dayDetail(), before: (WidgetTester t) async {
      await _tap(t, find.byTooltip('Save as place'));
    }),
  );
  shotTest(
    'DailyHistory',
    (WidgetTester t) => shoot(
      t,
      'DailyHistory',
      DailyHistoryScreen(
        member: sam,
        today: _on26(14, 14),
        tileProvider: _Tiles(),
        loader: (String _, DateTime __) async => _replay(),
      ),
      before: (WidgetTester t) async {
        // 8:51 AM.
        t.widget<Slider>(find.byType(Slider)).onChanged!(531 / 854);
      },
    ),
  );
  shotTest(
    'MemberProfile',
    (WidgetTester t) => shoot(
      t,
      'MemberProfile',
      MemberProfileScreen(
        member: _in(
          const Member(
            id: 'sam',
            name: 'Sam',
            position: LatLng(40, -100),
            batteryPercent: 54,
            status: MemberStatus.normal,
            address: '500 Cedar Ave',
            avatarColor: Color(0xFF7DD3FC),
            accuracyMeters: 12.19,
          ),
          _work,
        ),
        selfUserId: 'alex',
        adminService: _Admin(),
        tileProvider: _Tiles(),
        now: _on26(14, 14),
      ),
      height: 1220,
    ),
  );
  shotTest(
    'MemberEdit',
    (WidgetTester t) => shoot(
      t,
      'MemberEdit',
      const MemberEditScreen(memberId: 'sam', initialName: 'Sam', initialPhone: '+15550100142'),
    ),
  );
  shotTest(
    'MemberSafety',
    (WidgetTester t) => shoot(
      t,
      'MemberSafety',
      MemberSafetyScreen(
        userId: 'sam',
        name: 'Sam',
        service: _Keys(TrustLevel.seen),
        ownerApprovedDeviceIds: const <String>{'d2'},
      ),
      height: 1046,
    ),
  );
  shotTest(
    'MemberSafety2',
    (WidgetTester t) => shoot(
      t,
      'MemberSafety2',
      MemberSafetyScreen(
        userId: 'sam',
        name: 'Sam',
        service: _Keys(TrustLevel.verifiedChanged),
        ownerApprovedDeviceIds: const <String>{'d2'},
      ),
      height: 1248,
      before: (WidgetTester t) async {
        await _reveal(t, find.byType(TextField));
        await t.enterText(find.byType(TextField), '48213 90574 16630');
        await _tap(t, find.text('Compare'));
        FocusManager.instance.primaryFocus?.unfocus();
      },
    ),
  );
  shotTest(
    'Places',
    (WidgetTester t) => shoot(
      t,
      'Places',
      PlacesScreen(
        tileProvider: _Tiles(),
        loader: () async => PlacesSnapshot(
          places: <Place>[_home, _work],
          role: 'admin',
          userId: 'alex',
          members: <Member>[_in(alex, _home), _in(sam, _work)],
        ),
      ),
    ),
  );
  shotTest('PlacePicker', (WidgetTester t) async {
    ServerFeatures.instance.apply(<String, dynamic>{
      'geocoder': <String, dynamic>{'enabled': true, 'autocomplete': true},
    });
    addTearDown(ServerFeatures.instance.reset);
    await shoot(
      t,
      'PlacePicker',
      PlacePickerScreen(
        placeName: 'Home',
        icon: Icons.home,
        type: 'home',
        initial: _home,
        tileProvider: _Tiles(),
        circleLoader: () async => const <Circle>[
          Circle(id: 'c2', name: 'Weekend', role: 'member', sharingEnabled: true, memberCount: 2),
        ],
      ),
      height: 990,
    );
  });
  shotTest(
    'PlaceRules',
    (WidgetTester t) => shoot(
      t,
      'PlaceRules',
      PlaceAlertRulesScreen(memberId: 'sam', memberName: 'Sam', service: _Rules()),
    ),
  );
}
