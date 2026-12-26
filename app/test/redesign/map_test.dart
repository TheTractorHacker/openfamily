import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' hide Circle, Path;
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/models/place.dart';
import 'package:openfamily/models/trip.dart';
import 'package:openfamily/services/attention_service.dart';
import 'package:openfamily/services/history_service.dart';
import 'package:openfamily/services/member_day_service.dart';
import 'package:openfamily/services/offline/server_reachability.dart';
import 'package:openfamily/services/place_alert_rules_service.dart';
import 'package:openfamily/services/sharing_service.dart';
import 'package:openfamily/services/weekly_summary_service.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/attention_center.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:openfamily/widgets/location_tab_view.dart';
import 'package:openfamily/widgets/map_strip.dart';
import 'package:openfamily/widgets/member_avatar_bubble.dart';
import 'package:openfamily/widgets/sharing_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';

/// Pictures of the map tab, a person, the attention centre, the sharing sheet and the circle
/// switcher, next to the mockups Main, MapPlaces, Person, Attention, SharingSheet(2) and
/// CircleSwitcher.
///
///     OF_SHOTS=/tmp/shots flutter test test/redesign/map_test.dart
const Color _sky = Color(0xFF7DD3FC);
const Color _pink = Color(0xFFF9A8D4);
const LatLng _here = LatLng(37.77, -122.41);

DateTime _at(int h, int m) {
  final DateTime n = DateTime.now();
  return DateTime(n.year, n.month, n.day, h, m);
}

Member _alex() => Member(
      id: 'alex',
      name: 'Alex',
      isSelf: true,
      position: _here,
      status: MemberStatus.normal,
      batteryPercent: 86,
      address: 'Home',
      movement: MovementType.home,
      lastSeen: DateTime.now(),
      placePresence: PlacePresence(placeId: 'p1', placeName: 'Home', isAt: true, since: _at(17, 40)),
    );

Member _sam() => Member(
      id: 'sam',
      name: 'Sam',
      position: _here,
      avatarColor: _sky,
      status: MemberStatus.normal,
      batteryPercent: 54,
      address: 'Work',
      phone: '555 0100',
      lastSeen: DateTime.now().subtract(const Duration(minutes: 2, seconds: 5)),
      placePresence: PlacePresence(placeId: 'p2', placeName: 'Work', isAt: true, since: _at(9, 2)),
    );

Member _jordan() => Member(
      id: 'jordan',
      name: 'Jordan',
      position: _here,
      avatarColor: _pink,
      status: MemberStatus.normal,
      batteryPercent: 71,
      address: 'Cedar Ave',
      movement: MovementType.car,
      speedMph: 32,
      lastSeen: DateTime.now(),
      fixTime: DateTime.now(),
    );

List<Member> _people() => <Member>[_alex(), _sam(), _jordan()];

Future<List<Place>> _places() async => const <Place>[
      Place(
        id: 'p1',
        name: 'Home',
        icon: Icons.home,
        address: '24 Maple St',
        position: _here,
        radiusMeters: 150,
        type: 'home',
      ),
      Place(
        id: 'p2',
        name: 'Work',
        icon: Icons.work,
        address: '500 Cedar Ave',
        position: _here,
        radiusMeters: 150,
        type: 'work',
      ),
    ];

const Circle _family =
    Circle(id: 'c1', name: 'Family', role: 'admin', sharingEnabled: true, memberCount: 3, isPrimary: true);
const Circle _trip = Circle(id: 'c2', name: 'Road trip', role: 'admin', sharingEnabled: true, memberCount: 2);
const Circle _school = Circle(id: 'c3', name: 'School run', role: 'member', sharingEnabled: false, memberCount: 2);

/// The mockups' drawn streets.
class _Streets extends CustomPainter {
  const _Streets({required this.dark, this.person = false});

  final bool dark;
  final bool person;

  @override
  void paint(Canvas canvas, Size size) {
    Paint line(double w, int color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w
      ..color = dark ? Color(color) : Colors.white;
    void lines(List<List<double>> all) {
      for (final List<double> l in all) {
        canvas.drawLine(Offset(l[0], l[1]), Offset(l[2], l[3]), line(7, 0xFF222227));
      }
    }

    canvas.drawRect(Offset.zero & size, Paint()..color = Color(dark ? 0xFF131316 : 0xFFE8E8EA));
    if (person) {
      lines(<List<double>>[
        <double>[-10, 90, 400, 90],
        <double>[-10, 232, 400, 200],
        <double>[80, -10, 80, 300],
        <double>[180, -10, 210, 300],
        <double>[320, -10, 296, 300],
      ]);
      canvas.drawPath(
        Path()
          ..moveTo(-10, 160)
          ..cubicTo(110, 170, 250, 130, 400, 60),
        line(13, 0xFF2E2E35),
      );
      const Offset at = Offset(195, 150);
      canvas
        ..drawCircle(at, 56, Paint()..color = _sky.withValues(alpha: .12))
        ..drawCircle(at, 56, Paint()
          ..style = PaintingStyle.stroke
          ..color = _sky.withValues(alpha: .5));
      return;
    }
    if (dark) {
      canvas
        ..drawPath(
          Path()
            ..moveTo(250, 0)
            ..cubicTo(300, 90, 370, 120, 390, 135)
            ..lineTo(390, 0)
            ..close(),
          Paint()..color = const Color(0xFF101B27),
        )
        ..drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(30, 300, 96, 70), const Radius.circular(10)),
          Paint()..color = const Color(0xFF132019),
        );
    }
    lines(<List<double>>[
      <double>[-10, 190, 400, 190],
      <double>[-10, 262, 400, 232],
      <double>[-10, 400, 400, 400],
      <double>[70, -10, 70, 520],
      <double>[150, -10, 190, 520],
      <double>[300, -10, 268, 520],
      <double>[-10, 110, 400, 76],
    ]);
    canvas
      ..drawPath(
        Path()
          ..moveTo(-10, 335)
          ..cubicTo(90, 330, 190, 300, 400, 160),
        line(13, 0xFF2E2E35),
      )
      ..drawPath(
        Path()
          ..moveTo(225, -10)
          ..cubicTo(215, 160, 245, 320, 340, 520),
        line(13, 0xFF2E2E35),
      );
    void word(String s, double x, double y) => (TextPainter(
          text: TextSpan(
            text: s,
            style: TextStyle(fontFamily: 'Inter', fontSize: 11, color: Color(dark ? 0xFF8B8B93 : 0xFF66666C)),
          ),
          textDirection: TextDirection.ltr,
        )..layout())
            .paint(canvas, Offset(x, y - 11));
    word('Maple St', 14, 184);
    word('Cedar Ave', 256, 394);
    word('Elm Park', 40, 342);
  }

  @override
  bool shouldRepaint(_Streets old) => old.dark != dark || old.person != person;
}

/// The drawn map with the real avatar bubbles of the app on it.
class _DrawnMap extends StatelessWidget {
  const _DrawnMap({this.person = false});

  final bool person;

  Widget _pin(Member m, double x, double y, {bool selected = false}) => Positioned(
        left: x - MemberAvatarBubble.markerWidth / 2,
        top: y - MemberAvatarBubble.avatarBox / 2,
        child: MemberAvatarBubble(member: m, selected: selected),
      );

  @override
  Widget build(BuildContext context) => ClipRect(
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: CustomPaint(
                painter: _Streets(dark: Theme.of(context).brightness == Brightness.dark, person: person),
              ),
            ),
            if (person)
              _pin(_sam(), 195, 150, selected: true)
            else ...<Widget>[_pin(_sam(), 84, 242), _pin(_jordan(), 294, 222), _pin(_alex(), 200, 330)],
          ],
        ),
      );
}

class _Alerts implements MemberPlaceAlertsApi {
  @override
  Future<bool> enabled(String memberId) async => true;
  @override
  Future<void> setEnabled(String memberId, bool value) async {}
}

class _Weekly implements WeeklySummaryApi {
  @override
  Future<WeeklySummary> load() async => const WeeklySummary(members: <WeeklyMember>[
        WeeklyMember(userId: 'sam', name: 'Sam', current: WeekStat(), previous: WeekStat()),
      ]);
}

Future<MemberDay> _day(Member _, DateTime __) async {
  final Trip t = Trip(
    id: 't1',
    userId: 'sam',
    startedAt: _at(8, 38),
    endedAt: _at(9, 0),
    durationS: 22 * 60,
    distanceM: 8.4 * 1609.344,
    maxSpeedMps: 48 / 2.2369363,
    avgSpeedMps: 10,
    mode: TripMode.driving,
    speedSource: 'gps',
    start: _here,
    end: _here,
  );
  HistoryVisit visit(String name, String type, DateTime a, DateTime b) => HistoryVisit(
        arrivedAt: a,
        departedAt: b,
        position: _here,
        placeName: name,
        placeType: type,
        kind: 'place',
      );
  return MemberDay(
    trips: <DayTrip>[DayTrip(trip: t, detailLoaded: true, fromName: 'Home', toName: 'Work')],
    places: <HistoryVisit>[
      visit('Home', 'home', _at(0, 0), _at(8, 38)),
      visit('Work', 'work', _at(9, 2), _at(23, 59)),
    ],
  );
}

/// The map tab as the app shell shows it.
class _MapTab extends StatelessWidget {
  const _MapTab({this.person, this.strip = false, this.warnings = false, this.stale = false, this.solo = false});

  final String? person;
  final bool strip;

  /// Sharing is paused in this circle and location is off.
  final bool warnings;

  /// Sam's phone went quiet.
  final bool stale;

  /// Nobody else is here yet.
  final bool solo;

  List<Member> get _roster => <Member>[
        for (final Member m in _people())
          if (!solo || m.id == 'alex')
            stale && m.id == 'sam'
                ? m.copyWith(
                    status: MemberStatus.stopped, lastSeen: DateTime.now().subtract(const Duration(hours: 3)))
                : m,
      ];

  @override
  Widget build(BuildContext context) => Scaffold(
        body: LocationTabView(
          map: _DrawnMap(person: person != null),
          circleName: 'Family',
          circles: const <Circle>[_family, _trip, _school],
          members: _roster,
          selfId: 'alex',
          circleSharingPaused: warnings,
          onResumeCircleSharing: () {},
          locationOff: warnings,
          onEnableLocation: () {},
          placesLoader: _places,
          personId: person,
          onClosePerson: () {},
          placeAlerts: _Alerts(),
          weeklyApi: _Weekly(),
          dayLoader: _day,
          onSelectCircle: (_) {},
          onOpenCircle: (_) {},
          onManageCircles: () {},
          onOpenSettings: () {},
          onInvite: () {},
          onCheckIn: () {},
          onOpenSharing: () {},
          onSos: () {},
          onLocate: () {},
          onToggleSatellite: () {},
          onOpenPlaces: () {},
          topOverlay: strip
              ? MapStrip(message: 'Your updates may arrive late', actionLabel: 'Fix', onAction: () {}, onTap: () {})
              : null,
        ),
        bottomNavigationBar: person != null
            ? null
            : DsTabBar(
                tabs: const <DsTab>[
                  DsTab(icon: OrbIcons.pin, label: 'Map'),
                  DsTab(icon: OrbIcons.car, label: 'Driving'),
                  DsTab(icon: OrbIcons.shield, label: 'Safety'),
                  DsTab(icon: OrbIcons.people, label: 'Circle'),
                ],
                selectedIndex: 0,
                onSelected: (_) {},
              ),
      );
}

class _Attention extends AttentionService {
  _Attention(this._items) : super(reachability: ServerReachability(probe: () async => true));

  final List<AttentionItem> _items;

  @override
  List<AttentionItem> get value => _items;
}

const List<AttentionItem> _items = <AttentionItem>[
  AttentionItem(
    id: 'background',
    kind: AttentionKind.offline,
    severity: AttentionSeverity.critical,
    title: 'Location works only while Orbitly is open',
    why: 'Your circle stops seeing where you are until this is fixed.',
    action: 'Fix it',
    info: 'Orbitly needs the location permission "Allow all the time".',
  ),
  AttentionItem(
    id: 'nobody',
    kind: AttentionKind.nobodySending,
    severity: AttentionSeverity.warning,
    title: 'Nobody has sent an update in Family',
    why: "Sam's phone has not received the circle key yet.",
    action: 'Fix it',
    secondary: 'Not now',
  ),
  AttentionItem(
    id: 'server',
    kind: AttentionKind.nobodySending,
    severity: AttentionSeverity.warning,
    title: 'Use the server for Family?',
    why: 'Your server then keeps your locations, so maps, history and driving reports just work.',
    action: 'Use the server',
    secondary: 'Keep on my phone',
    info: 'Or keep your location on your phone: it is shared privately, encrypted from phone to phone, with no '
        'reports unless you turn on phone reports. You can change this later in the circle settings.',
  ),
  AttentionItem(
    id: 'update',
    kind: AttentionKind.updateAvailable,
    severity: AttentionSeverity.warning,
    title: 'A newer Orbitly is available',
    why: 'Your version keeps working; the update brings fixes.',
    action: 'How to update',
    secondary: 'Not now',
  ),
];

class _Sharing implements SharingService {
  List<ShareLink> links = const <ShareLink>[];

  @override
  Future<ShareLink> createShareLink({required int minutes, String label = ''}) async {
    final DateTime end = DateTime.now().add(Duration(minutes: minutes, seconds: 20));
    links = <ShareLink>[ShareLink(id: 'l1', expiresAt: end)];
    return ShareLink(id: 'l1', expiresAt: end, url: 'https://orbitly.example/s/1');
  }

  @override
  Future<List<ShareLink>> shareLinks() async => links;
  @override
  Future<SharingPause> pauseStatus() async => const SharingPause(paused: false);
  @override
  Future<LiveShares> liveShares() async => LiveShares(outgoing: <LiveShare>[
        LiveShare(
          id: 's1',
          userId: 'sam',
          name: 'Sam',
          expiresAt: DateTime.now().add(const Duration(minutes: 45, seconds: 20)),
        ),
      ]);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void _openSharing(BuildContext context) => showDsSheet<void>(
      context,
      builder: (_) => SharingSheet(
        members: _people(),
        selfId: 'alex',
        service: _Sharing(),
        showPreviewMap: false,
        shareUrl: (_) async {},
      ),
    );

Future<void> _settle(WidgetTester t) async {
  for (int i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tapText(WidgetTester t, String s) async {
  await t.tap(find.text(s).last);
  await _settle(t);
}

/// How one picture is taken.
class _Look {
  const _Look(this.suffix,
      {this.width = 390, this.tall, this.dark = true, this.scale = 1, this.bars = EdgeInsets.zero});

  final String suffix;
  final double width;

  /// Height of the phone; null keeps the height the mockup was drawn at.
  final double? tall;
  final bool dark;
  final double scale;
  final EdgeInsets bars;
}

typedef _Draw = Future<void> Function(WidgetTester t, _Look look);

Future<void> _shoot(WidgetTester t, String name, _Look k, Widget screen,
        {double height = 844, Future<void> Function(WidgetTester t)? before}) =>
    shoot(t, '$name${k.suffix}', screen,
        pushed: false,
        width: k.width,
        height: k.tall ?? height,
        dark: k.dark,
        textScale: k.scale,
        padding: k.bars,
        before: before);

final Map<String, _Draw> _screens = <String, _Draw>{
  'Main': (WidgetTester t, _Look k) => _shoot(t, 'Main', k, const _MapTab(strip: true)),
  'MapPlaces': (WidgetTester t, _Look k) =>
      _shoot(t, 'MapPlaces', k, const _MapTab(), before: (WidgetTester t) => _tapText(t, 'Places')),
  'Person': (WidgetTester t, _Look k) => _shoot(t, 'Person', k, const _MapTab(person: 'sam')),
  'CircleSwitcher': (WidgetTester t, _Look k) =>
      _shoot(t, 'CircleSwitcher', k, const _MapTab(), before: (WidgetTester t) => _tapText(t, 'Family')),
  'Attention': (WidgetTester t, _Look k) async {
    final _Attention svc = _Attention(_items);
    addTearDown(svc.dispose);
    await _shoot(t, 'Attention', k, const _MapTab(), height: 1040, before: (WidgetTester t) async {
      final BuildContext c = t.element(find.byType(LocationTabView));
      showDsSheet<void>(c, builder: (_) => AttentionSheet(service: svc, actions: const AttentionActions(), host: c));
      await _settle(t);
      final Finder more = find.byKey(const Key('attention-info-server'));
      if (more.evaluate().isEmpty) return;
      await t.ensureVisible(more);
      await _settle(t);
      await t.tap(more);
      await _settle(t);
    });
  },
  'SharingSheet': (WidgetTester t, _Look k) =>
      _shoot(t, 'SharingSheet', k, const _MapTab(), height: 900, before: (WidgetTester t) async {
        _openSharing(t.element(find.byType(LocationTabView)));
        await _settle(t);
        await t.ensureVisible(find.text('Start sharing'));
        await _settle(t);
        await _tapText(t, 'Start sharing');
      }),
  'SharingSheet2': (WidgetTester t, _Look k) =>
      _shoot(t, 'SharingSheet2', k, const _MapTab(), height: 980, before: (WidgetTester t) async {
        _openSharing(t.element(find.byType(LocationTabView)));
        await _settle(t);
        for (final String key in <String>['more-person', 'more-pause', 'more-checkin']) {
          final Finder row = find.byKey(ValueKey<String>(key));
          await t.ensureVisible(row);
          await _settle(t);
          await t.tap(row);
          await _settle(t);
        }
        for (final (String key, bool last) in const <(String, bool)>[('checkin-sam', false), ('share-person', true)]) {
          await t.ensureVisible(find.byKey(ValueKey<String>(key)));
          await _settle(t);
          await t.tap(find.byKey(ValueKey<String>(key)));
          await _settle(t);
          if (last) await _tapText(t, 'Jordan');
        }
        await t.drag(find.byType(SingleChildScrollView).last, const Offset(0, -2000));
        await _settle(t);
      }),
  // States the mockups do not draw.
  'StateWarnings': (WidgetTester t, _Look k) => _shoot(t, 'StateWarnings', k, const _MapTab(warnings: true)),
  'StatePersonWarnings': (WidgetTester t, _Look k) =>
      _shoot(t, 'StatePersonWarnings', k, const _MapTab(person: 'sam', warnings: true)),
  'StateStale': (WidgetTester t, _Look k) => _shoot(t, 'StateStale', k, const _MapTab(person: 'sam', stale: true)),
  'StateSelf': (WidgetTester t, _Look k) => _shoot(t, 'StateSelf', k, const _MapTab(person: 'alex')),
  'StateDriver': (WidgetTester t, _Look k) => _shoot(t, 'StateDriver', k, const _MapTab(person: 'jordan')),
  'StateSolo': (WidgetTester t, _Look k) => _shoot(t, 'StateSolo', k, const _MapTab(solo: true)),
  'StateMore': (WidgetTester t, _Look k) =>
      _shoot(t, 'StateMore', k, const _MapTab(person: 'sam'), before: (WidgetTester t) async {
        for (int i = 0; i < 3; i++) {
          await t.drag(find.byType(CustomScrollView).last, const Offset(0, -500));
          await _settle(t);
        }
      }),
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  const EdgeInsets android = EdgeInsets.only(top: 24, bottom: 24);
  const EdgeInsets iphone = EdgeInsets.only(top: 59, bottom: 34);
  _screens.forEach((String name, _Draw draw) {
    for (final _Look k in const <_Look>[
      _Look(''),
      _Look('_light', dark: false),
      _Look('_13', scale: 1.3),
      _Look('_2x', scale: 2),
      _Look('_small', width: 360, tall: 740, bars: android),
      _Look('_ios', width: 393, tall: 852, bars: iphone),
    ]) {
      shotTest('$name${k.suffix}', (WidgetTester t) => draw(t, k));
    }

    // Always run, without pictures: an overflow is an exception and fails the test.
    for (final _Look k in const <_Look>[
      _Look('', tall: 844),
      _Look('', width: 360, tall: 740, bars: android),
      _Look('', width: 360, tall: 740, bars: android, scale: 1.3),
      _Look('', width: 393, tall: 852, bars: iphone, scale: 1.3),
      _Look('', width: 360, tall: 740, bars: android, scale: 2),
    ]) {
      testWidgets('$name fits ${k.width.toInt()}x${k.tall!.toInt()} at text ${k.scale}', (WidgetTester t) async {
        await draw(t, k);
        expect(t.takeException(), isNull);
      }, skip: shotDir != null);
    }
  });
}
