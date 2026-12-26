import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/screens/circle_detail_screen.dart';
import 'package:openfamily/screens/circle_tab_screen.dart';
import 'package:openfamily/screens/circles_screen.dart';
import 'package:openfamily/screens/families_screen.dart';
import 'package:openfamily/screens/invite_screen.dart';
import 'package:openfamily/services/e2ee/e2ee_models.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:openfamily/widgets/private_circle_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/circles_screens_test.dart' show FakeCircleService;
import '../support/fake_processing_controller.dart';
import 'harness.dart';

/// Pictures of the circle, encryption and processing pages next to the mockups
/// (docs/ux/DESIGN_SYSTEM.md). Skipped unless OF_SHOTS names an output directory.

// Ids whose colours are the mockups' sky and pink.
const String sam = 'sam7';
const String jordan = 'jordan5';

const List<CircleMember> _family = <CircleMember>[
  CircleMember(userId: 'me', name: 'Alex', role: 'admin', sharingEnabled: true),
  CircleMember(userId: sam, name: 'Sam', role: 'member', sharingEnabled: true),
  CircleMember(userId: jordan, name: 'Jordan', role: 'member', sharingEnabled: false),
];

class _Circles extends FakeCircleService {
  _Circles(List<CircleMember> people) {
    members = people;
    circles = <Circle>[
      const Circle(id: 'c1', name: 'Family', role: 'admin', sharingEnabled: true, memberCount: 3, isPrimary: true),
      _trip,
      const Circle(id: 'c3', name: 'School run', role: 'member', sharingEnabled: false, memberCount: 2),
    ];
  }

  static final Circle _trip = Circle(
    id: 'c2',
    name: 'Road trip',
    role: 'admin',
    sharingEnabled: true,
    memberCount: 2,
    expiresAt: DateTime.now().toUtc().add(const Duration(days: 2, hours: 5)),
  );

  @override
  Future<List<CircleInvite>> listInvites(String id) async => <CircleInvite>[
        const CircleInvite(id: 'i1', code: 'K7M4QX', role: 'member', maxUses: 5, uses: 1),
      ];
}

/// Runs [body] with every HTTP call answered from [routes] (path suffix to JSON), else 404.
Future<T> _http<T>(Map<String, Object> routes, Future<T> Function() body) => http.runWithClient(
      body,
      () => MockClient((http.Request r) async {
        for (final MapEntry<String, Object> e in routes.entries) {
          if (r.url.path.endsWith(e.key)) return http.Response(jsonEncode(e.value), 200);
        }
        return http.Response('{"error":"not found"}', 404);
      }),
    );

void main() {
  setUp(() async {
    if (shotDir == null) return;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    ServerConfig.instance.debugReset();
    await ServerConfig.instance.setUrl('https://home.example.com');
  });

  Widget tabs(Widget child) => Scaffold(
        body: child,
        bottomNavigationBar: DsTabBar(
          selectedIndex: 3,
          onSelected: (_) {},
          tabs: const <DsTab>[
            DsTab(icon: OrbIcons.pin, label: 'Map'),
            DsTab(icon: OrbIcons.car, label: 'Driving'),
            DsTab(icon: OrbIcons.shield, label: 'Safety'),
            DsTab(icon: OrbIcons.people, label: 'Circle'),
          ],
        ),
      );

  /// The three looks every page must hold up in: the mockup, light, and 200% text.
  void looks(String name, Future<void> Function(WidgetTester t, String file, bool dark, double scale) body) {
    shotTest(name, (WidgetTester t) => body(t, name, true, 1));
    shotTest('$name light', (WidgetTester t) => body(t, '${name}_light', false, 1));
    shotTest('$name x2', (WidgetTester t) => body(t, '${name}_x2', true, 2));
  }

  looks('Circle', (WidgetTester t, String f, bool dark, double scale) {
    final _Circles svc = _Circles(_family);
    return shoot(t, f, tabs(CircleTabScreen(
      members: ValueNotifier<List<Member>>(const <Member>[
        Member(id: 'me', name: 'Alex', position: null, status: MemberStatus.normal, batteryPercent: 80, address: '', isSelf: true),
      ]),
      userId: ValueNotifier<String?>('me'),
      circleId: ValueNotifier<String?>('c1'),
      service: svc,
    )), pushed: false, dark: dark, textScale: scale);
  });

  looks('Invite', (WidgetTester t, String f, bool dark, double scale) => shoot(
        t,
        f,
        InviteScreen(circleName: 'Family', createCode: () async => 'K7M4QX'),
        dark: dark,
        textScale: scale,
        before: (WidgetTester t) => t.tap(find.text('Create invite code')),
      ));
  shotTest('Invite before', (WidgetTester t) => shoot(t, 'Invite_before', const InviteScreen(circleName: 'Family')));

  looks('Circles', (WidgetTester t, String f, bool dark, double scale) =>
      shoot(t, f, CirclesScreen(service: _Circles(_family)), dark: dark, textScale: scale));

  Widget detail() => CircleDetailScreen(
        circle: _Circles(_family).circles.first.copyWith(e2eeMode: 'private', serverAssist: true, myLaneServer: true),
        service: _Circles(_family),
        processing: FakeProcessingController(FakeProcessingController.snapshot()),
        e2ee: const CircleE2eeState(circleId: 'c1', mode: 'private', epoch: 1, rekeyRequired: false, members: <CircleE2eeMember>[]),
      );
  looks('CircleDetail', (WidgetTester t, String f, bool dark, double scale) =>
      shoot(t, f, detail(), height: scale > 1 ? 2600 : 1204, dark: dark, textScale: scale));

  looks('CircleDetail2', (WidgetTester t, String f, bool dark, double scale) => shoot(
        t,
        f,
        CircleDetailScreen(circle: _Circles(_family).circles.first.copyWith(role: 'admin'), service: _Circles(_family)),
        height: 1140,
        dark: dark,
        textScale: scale,
        open: PrivateCircleDialog.show,
      ));

  looks('CircleSheet', (WidgetTester t, String f, bool dark, double scale) {
    final _Circles svc = _Circles(_family.sublist(0, 2));
    return shoot(t, f, CircleDetailScreen(circle: svc.circles[1], service: svc),
        dark: dark, textScale: scale, before: (WidgetTester t) => t.tap(find.text('Change')));
  });

  final Map<String, Object> family = <String, Object>{
    '/family': <String, Object>{'name': 'Family', 'role': 'admin', 'user_id': 'me'},
    '/family/members': <Object>[
      <String, Object>{'id': 'me', 'name': 'Alex', 'role': 'admin'},
      <String, Object>{'id': sam, 'name': 'Sam', 'role': 'member'},
      <String, Object>{'id': jordan, 'name': 'Jordan', 'role': 'child'},
    ],
  };
  looks('Families', (WidgetTester t, String f, bool dark, double scale) =>
      _http(family, () => shoot(t, f, const FamiliesScreen(), dark: dark, textScale: scale)));
  looks('Families2', (WidgetTester t, String f, bool dark, double scale) =>
      _http(const <String, Object>{}, () => shoot(t, f, const FamiliesScreen(), dark: dark, textScale: scale)));
}
