import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:openfamily/models/bubble.dart';
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/models/security_models.dart';
import 'package:openfamily/screens/bubble_create_screen.dart';
import 'package:openfamily/screens/bubbles_screen.dart';
import 'package:openfamily/screens/circle_detail_screen.dart';
import 'package:openfamily/screens/circle_tab_screen.dart';
import 'package:openfamily/screens/circles_screen.dart';
import 'package:openfamily/screens/encryption_circle_screen.dart';
import 'package:openfamily/screens/encryption_keys_screen.dart';
import 'package:openfamily/screens/encryption_widgets.dart';
import 'package:openfamily/screens/families_screen.dart';
import 'package:openfamily/screens/invite_screen.dart';
import 'package:openfamily/screens/issue_reset_code_screen.dart';
import 'package:openfamily/screens/key_log_screen.dart';
import 'package:openfamily/screens/link_device_screen.dart';
import 'package:openfamily/screens/my_processing_screen.dart';
import 'package:openfamily/screens/processing_policy_screen.dart';
import 'package:openfamily/screens/processing_screen.dart';
import 'package:openfamily/screens/viewer_approval_screen.dart';
import 'package:openfamily/services/e2ee/e2ee_crypto.dart';
import 'package:openfamily/services/e2ee/e2ee_models.dart';
import 'package:openfamily/services/e2ee/e2ee_service.dart';
import 'package:openfamily/services/e2ee/e2ee_trust.dart';
import 'package:openfamily/services/e2ee/e2ee_vault.dart';
import 'package:openfamily/services/e2ee/lanes_store.dart';
import 'package:openfamily/services/e2ee/processing_controller.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:openfamily/widgets/private_circle_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/bubble_screens_test.dart' show FakeBubbleService;
import '../screens/circles_screens_test.dart' show FakeCircleService;
import '../support/fake_e2ee_server.dart';
import '../support/fake_processing_controller.dart';
import '../support/fake_security_api.dart';
import '../support/viewer_fixture.dart';
import 'harness.dart';

/// Pictures of the circle, encryption and processing pages next to the mockups
/// (docs/ux/DESIGN_SYSTEM.md). The pictures are skipped unless OF_SHOTS names an output directory;
/// the small-phone layout checks always run.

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

/// The phone the layout checks draw every page on instead of the mockup's frame.
({Size size, double textScale})? _phone;

Future<void> draw(
  WidgetTester t,
  String name,
  Widget screen, {
  double height = 844,
  bool dark = true,
  double textScale = 1,
  bool pushed = true,
  void Function(BuildContext context)? open,
  Future<void> Function(WidgetTester t)? before,
}) =>
    shoot(
      t,
      name,
      screen,
      width: _phone?.size.width ?? 390,
      height: _phone?.size.height ?? height,
      dark: dark,
      textScale: _phone?.textScale ?? textScale,
      // The layout checks also leave room for the system bars.
      padding: _phone == null ? EdgeInsets.zero : const EdgeInsets.only(top: 24, bottom: 24),
      pushed: pushed,
      open: open,
      before: before,
    );

/// Always runs (no pictures needed): [body] draws a page on a small phone with larger text, once as
/// tall as the phone (dialogs, pinned buttons) and once tall enough to build every row. An overflow
/// fails the test.
void fits(String name, Future<void> Function(WidgetTester t, String file) body) {
  for (final double h in <double>[740, 4000]) {
    for (final double scale in <double>[1, 1.3]) {
      testWidgets('$name fits 360x${h.toInt()} at text scale $scale', (WidgetTester t) async {
        _phone = (size: Size(360, h), textScale: scale);
        addTearDown(() => _phone = null);
        await body(t, 'fit_${name.replaceAll(' ', '_')}_${h.toInt()}_${scale == 1 ? '100' : '130'}');
        expect(t.takeException(), isNull);
      });
    }
  }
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
    fits(name, (WidgetTester t, String f) => body(t, f, true, 1));
  }

  looks('Circle', (WidgetTester t, String f, bool dark, double scale) {
    final _Circles svc = _Circles(_family);
    return draw(t, f, tabs(CircleTabScreen(
      members: ValueNotifier<List<Member>>(const <Member>[
        Member(id: 'me', name: 'Alex', position: null, status: MemberStatus.normal, batteryPercent: 80, address: '', isSelf: true),
      ]),
      userId: ValueNotifier<String?>('me'),
      circleId: ValueNotifier<String?>('c1'),
      service: svc,
    )), pushed: false, dark: dark, textScale: scale);
  });

  looks('Invite', (WidgetTester t, String f, bool dark, double scale) => draw(
        t,
        f,
        InviteScreen(circleName: 'Family', createCode: () async => 'K7M4QX'),
        dark: dark,
        textScale: scale,
        before: (WidgetTester t) => t.tap(find.text('Create invite code')),
      ));
  shotTest('Invite before', (WidgetTester t) => draw(t, 'Invite_before', const InviteScreen(circleName: 'Family')));

  looks('Circles', (WidgetTester t, String f, bool dark, double scale) =>
      draw(t, f, CirclesScreen(service: _Circles(_family)), dark: dark, textScale: scale));

  Widget detail() => CircleDetailScreen(
        circle: _Circles(_family).circles.first.copyWith(e2eeMode: 'private', serverAssist: true, myLaneServer: true),
        service: _Circles(_family),
        processing: FakeProcessingController(FakeProcessingController.snapshot()),
        e2ee: const CircleE2eeState(circleId: 'c1', mode: 'private', epoch: 1, rekeyRequired: false, members: <CircleE2eeMember>[]),
      );
  looks('CircleDetail', (WidgetTester t, String f, bool dark, double scale) =>
      draw(t, f, detail(), height: scale > 1 ? 2600 : 1204, dark: dark, textScale: scale));

  looks('CircleDetail2', (WidgetTester t, String f, bool dark, double scale) => draw(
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
    return draw(t, f, CircleDetailScreen(circle: svc.circles[1], service: svc),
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
      _http(family, () => draw(t, f, const FamiliesScreen(), dark: dark, textScale: scale)));
  looks('Families2', (WidgetTester t, String f, bool dark, double scale) =>
      _http(const <String, Object>{}, () => draw(t, f, const FamiliesScreen(), dark: dark, textScale: scale)));

  // ------------------------------------------------------------- bubbles

  final DateTime afternoon = DateTime(2026, 12, 26, 14, 40);
  final Member samHere = Member(
    id: sam,
    name: 'Sam',
    position: const LatLng(40.7421, -73.9911),
    status: MemberStatus.normal,
    batteryPercent: 80,
    address: '',
  );
  looks('Bubbles', (WidgetTester t, String f, bool dark, double scale) => draw(
        t,
        f,
        BubblesScreen(
          now: () => afternoon,
          service: FakeBubbleService(
            list0: BubbleList(
              mine: <Bubble>[
                Bubble(
                  id: 'b1',
                  subjectId: sam,
                  subjectName: 'Sam',
                  center: const LatLng(1, 2),
                  radiusM: 200,
                  expiresAt: afternoon.add(const Duration(hours: 2, minutes: 10)),
                ),
              ],
              aboutMe: <BubbleAboutMe>[
                BubbleAboutMe(id: 'x', creatorName: 'Jordan', expiresAt: afternoon.add(const Duration(minutes: 40))),
              ],
            ),
          ),
        ),
        dark: dark,
        textScale: scale,
      ));
  Widget create() => BubbleCreateScreen(member: samHere, service: FakeBubbleService(), now: () => afternoon);
  looks('BubbleCreate', (WidgetTester t, String f, bool dark, double scale) =>
      draw(t, f, create(), dark: dark, textScale: scale));
  looks('BubbleCreate2', (WidgetTester t, String f, bool dark, double scale) => draw(t, f, create(),
      dark: dark, textScale: scale, before: (WidgetTester t) => t.tap(find.text('Continue'))));

  // ---------------------------------------------------------- encryption

  /// Alex (this phone), Sam and Jordan with keys; Alex made the private circle "Family".
  Future<_Keys> keys(WidgetTester t, {bool samNewPhone = false}) async {
    final _Keys k = _Keys();
    await t.runAsync(() async {
      k.server.names.addAll(<String, String>{uAlex: 'Alex', uSam: 'Sam', uJordan: 'Jordan'});
      k.server.circle(kFamily, members: <String>[uAlex, uSam, uJordan], admin: uAlex);
      k.server.circle(kTrip, members: <String>[uAlex, uSam], admin: uAlex);
      k.server.circle(kSchool, members: <String>[uAlex, uSam], admin: uSam);
      final E2eeService s = k.phone(uSam), j = k.phone(uJordan);
      await k.alex.registerThisDevice(label: 'This phone');
      await s.registerThisDevice();
      await j.registerThisDevice();
      await k.alex.enableCircle(kFamily);
      await k.alex.enableCircle(kTrip);
      await k.trust.markVerified(uJordan, k.server.activeOf(uJordan).map((DeviceKey d) => d.fingerprint));
      if (samNewPhone) await k.phone(uSam).registerThisDevice(reset: true);
      k.server.circles[kFamily]!.rekey = true;
      k.server.circles[kTrip]!.rekey = false;
    });
    return k;
  }

  Widget encryptionCircle(_Keys k) => EncryptionCircleScreen(
        circle: const Circle(id: kFamily, name: 'Family', role: 'admin', sharingEnabled: true, memberCount: 3, e2eeMode: 'private'),
        service: k.alex,
        laneFacts: (String _) async => (status: LaneStatus.serverAssisted, assist: true),
      );
  looks('EncryptionCircle', (WidgetTester t, String f, bool dark, double scale) async {
    final _Keys k = await keys(t, samNewPhone: true);
    await draw(t, f, encryptionCircle(k), height: scale > 1 ? 2900 : 1308, dark: dark, textScale: scale, before: _turns);
  });
  looks('EncryptionCircle2', (WidgetTester t, String f, bool dark, double scale) async {
    final _Keys k = await keys(t, samNewPhone: true);
    await draw(t, f, encryptionCircle(k), height: scale > 1 ? 1500 : 844, dark: dark, textScale: scale,
        before: (WidgetTester t) async {
      await _turns(t);
      await t.tap(find.text('Compare and approve'));
      await _turns(t);
    });
  });

  looks('EncryptionKeys', (WidgetTester t, String f, bool dark, double scale) async {
    final _Keys k = await keys(t);
    await draw(t, f, EncryptionKeysScreen(service: k.alex, circles: _PrivateCircles()),
        height: scale > 1 ? 3400 : 1592, dark: dark, textScale: scale, before: (WidgetTester t) async {
      await _turns(t);
      await t.scrollUntilVisible(find.byKey(const Key('keys-advanced')), 200, scrollable: find.byType(Scrollable).first);
      await t.tap(find.byKey(const Key('keys-advanced')));
    });
  });
  looks('EncryptionKeys2', (WidgetTester t, String f, bool dark, double scale) async {
    final _Keys k = await keys(t);
    k.vault.data['identity_user'] = Uint8List.fromList(<int>[0xff, 0xfe, 0xfd]);
    k.server.keys.clear();
    await draw(t, f, EncryptionKeysScreen(service: k.again(), circles: _PrivateCircles()),
        height: scale > 1 ? 1900 : 904, dark: dark, textScale: scale, before: _turns);
  });
  looks('KeyLog', (WidgetTester t, String f, bool dark, double scale) async {
    final _Keys k = await keys(t);
    await draw(t, f, KeyLogScreen(service: k.alex), height: scale > 1 ? 2300 : 1068, dark: dark, textScale: scale,
        before: (WidgetTester t) async {
      await _turns(t);
      await t.tap(find.text("Check the server's log now"));
      await _turns(t);
    });
  });

  looks('LinkDevice', (WidgetTester t, String f, bool dark, double scale) async {
    final _Keys k = _Keys();
    await draw(t, f, LinkDeviceScreen(service: k.alex), height: scale > 1 ? 1500 : 844, dark: dark, textScale: scale,
        before: (WidgetTester t) => t.tap(find.text('No other phone?')));
  });
  looks('LinkDevice2', (WidgetTester t, String f, bool dark, double scale) async {
    final _Keys k = await keys(t);
    final String request = (await t.runAsync(() => k.phone(uAlex).createLinkRequest()))!;
    await draw(t, f, LinkDeviceScreen(service: k.alex, role: LinkRole.existingPhone),
        height: scale > 1 ? 1500 : 844, dark: dark, textScale: scale, before: (WidgetTester t) async {
      await t.enterText(find.byKey(const Key('link-request-in')), request);
      await t.pump();
      await t.tap(find.byKey(const Key('link-check')));
      await _turns(t);
    });
  });
  shotTest('LinkDevice waiting', (WidgetTester t) async {
    final _Keys k = _Keys();
    await draw(t, 'LinkDevice_waiting', LinkDeviceScreen(service: k.alex, role: LinkRole.newPhone), height: 1000,
        before: (WidgetTester t) async {
      await t.tap(find.byKey(const Key('link-make-code')));
      await _turns(t);
    });
  });

  Future<(_Keys, String)> viewers(WidgetTester t) async {
    final _Keys k = await keys(t);
    final E2eeService s = k.phones[uSam]!;
    final String request = (await t.runAsync(() async {
      Future<void> pair(String owner, E2eeService phone, String kind, String name) async {
        final ViewerFixture v = await ViewerFixture.create(owner);
        final String ap = await phone.approveLinkRequest(await phone.inspectViewerRequest(await v.request(kind: kind, name: name)));
        await v.register(k.server, ap, kind: kind, label: name);
      }

      await pair(uAlex, k.alex, 'service', 'Dawarich at home');
      await k.alex.processPending(kFamily);
      // The bridge got its key before the circle had server processing; the browser waits for one.
      k.alex.skipAuto = true;
      k.alex.lanes = true;
      await pair(uAlex, k.alex, 'web', 'Kitchen browser');
      await pair(uSam, s, 'web', 'Office browser');
      return (await ViewerFixture.create(uAlex)).request(name: 'Kitchen browser');
    }))!;
    return (k, request);
  }

  Widget viewerScreen(_Keys k) => ViewerApprovalScreen(
        circle: const Circle(id: kFamily, name: 'Family', role: 'admin', sharingEnabled: true, memberCount: 3, e2eeMode: 'private'),
        service: k.alex,
      );
  looks('ViewerApproval', (WidgetTester t, String f, bool dark, double scale) async {
    final (_Keys k, _) = await viewers(t);
    await draw(t, f, viewerScreen(k), height: scale > 1 ? 2600 : 1024, dark: dark, textScale: scale, before: _turns);
  });
  looks('ViewerApproval2', (WidgetTester t, String f, bool dark, double scale) async {
    final (_Keys k, String request) = await viewers(t);
    await draw(t, f, viewerScreen(k), height: scale > 1 ? 2300 : 1016, dark: dark, textScale: scale,
        before: (WidgetTester t) async {
      await _turns(t);
      await t.enterText(find.byKey(const Key('viewer-code')), request);
      await t.tap(find.text('Check this code'));
      await _turns(t);
    });
  });

  looks('ResetCode', (WidgetTester t, String f, bool dark, double scale) => draw(
        t,
        f,
        IssueResetCodeScreen(selfId: 'me', api: _Security()),
        height: scale > 1 ? 1500 : 844,
        dark: dark,
        textScale: scale,
        before: (WidgetTester t) async {
          await t.tap(find.text('New code').first);
          await _turns(t);
          await t.tap(find.text('Issue code'));
          await _turns(t);
        },
      ));

  // ---------------------------------------------------------- processing

  const Circle private = Circle(id: 'c1', name: 'Family', role: 'admin', sharingEnabled: true, memberCount: 3, e2eeMode: 'private');
  ProcessingSnapshot snap({bool me = true, int optOut = E2ee.optOutAllowed}) => ProcessingSnapshot(
        circleId: 'c1',
        isPrivate: true,
        policy: StoredPolicy(assist: true, skGen: 1, defaultForNew: E2ee.lineServer, memberOptOut: optOut),
        status: me ? LaneStatus.serverAssisted : LaneStatus.phoneOnly,
        iAmAdmin: true,
        serverKeyShort: '7F3A 91C2 D04E 5B68',
        serverKeyDigits: '30715 88246 54093 17628 90351 42786 06519 73840 25964 81307 69472 13058',
        serverKeyFingerprint: fakeFp,
        viewers: const <ProcessingViewer>[ProcessingViewer('Alex', 'web')],
        members: <ProcessingMember>[
          ProcessingMember(
              userId: 'me', name: 'Alex', lane: me ? E2ee.lineServer : E2ee.linePhone, verified: true, isMe: true, isAdmin: true),
          const ProcessingMember(userId: sam, name: 'Sam', lane: E2ee.lineServer, verified: true, isMe: false, isAdmin: false),
          const ProcessingMember(userId: jordan, name: 'Jordan', lane: E2ee.linePhone, verified: false, isMe: false, isAdmin: false),
        ],
      );
  looks('Processing', (WidgetTester t, String f, bool dark, double scale) => draw(
      t, f, ProcessingScreen(circle: private, controller: FakeProcessingController(snap())),
      height: scale > 1 ? 3000 : 1364, dark: dark, textScale: scale));
  looks('Processing2', (WidgetTester t, String f, bool dark, double scale) => draw(
      t, f, ProcessingScreen(circle: private, controller: FakeProcessingController(snap(me: false))),
      height: scale > 1 ? 1500 : 844,
      dark: dark,
      textScale: scale,
      before: (WidgetTester t) => t.tap(find.text('Let the server process my data'))));
  shotTest('Processing opt out', (WidgetTester t) => draw(
      t, 'Processing_optout', ProcessingScreen(circle: private, controller: FakeProcessingController(snap())),
      before: (WidgetTester t) => t.tap(find.text('Let the server process my data'))));
  looks('ProcessingPolicy', (WidgetTester t, String f, bool dark, double scale) => draw(
      t, f, ProcessingPolicyScreen(circle: private, controller: FakeProcessingController(snap())),
      height: scale > 1 ? 1900 : 900, dark: dark, textScale: scale));
  looks('ProcessingPolicy2', (WidgetTester t, String f, bool dark, double scale) => draw(
      t, f, ProcessingPolicyScreen(circle: private, controller: FakeProcessingController(snap())),
      height: scale > 1 ? 1500 : 844,
      dark: dark,
      textScale: scale,
      before: (WidgetTester t) => t.tap(find.text('No, server processing is required'))));
  looks('MyProcessing', (WidgetTester t, String f, bool dark, double scale) => draw(
      t, f, MyProcessingScreen(controller: _PerCircle(snap()), circles: _PrivateCircles()),
      height: scale > 1 ? 1500 : 844, dark: dark, textScale: scale));

  for (final (double width, double scale) in <(double, double)>[(320, 1), (360, 1), (360, 1.15), (360, 1.3), (390, 1.3), (390, 2)]) {
    testWidgets('digit groups never touch at $width dp and text scale $scale', (WidgetTester t) async {
      const String digits = '30715 88246 54093 17628 90351 42786 06519 73840 25964 81307 69472 13058';
      _phone = (size: Size(width, 900), textScale: scale);
      addTearDown(() => _phone = null);
      await draw(t, 'digits_${width.toInt()}_$scale', const SizedBox(), open: (BuildContext context) {
        showDsDialog<void>(context,
            builder: (_) => const DsDialog(title: 'Compare', children: <Widget>[DigitBlock(digits: digits, copyLabel: null)]));
      });
      final List<String> groups = digits.split(' ');
      final List<Rect> at = <Rect>[for (final String g in groups) t.getRect(find.text(g))];
      for (int i = 1; i < at.length; i++) {
        if ((at[i].top - at[i - 1].top).abs() < 1) {
          expect(at[i].left - at[i - 1].right, greaterThan(6), reason: '${groups[i - 1]} and ${groups[i]}');
        }
      }
    });
  }

  // ------------------------------------------ states the mockups do not draw

  void state(String name, Future<void> Function(WidgetTester t, String file) body) {
    shotTest(name, (WidgetTester t) => body(t, name.replaceAll(' ', '_')));
    fits(name, body);
  }

  state('Invite before code', (WidgetTester t, String f) =>
      draw(t, f, InviteScreen(circleName: 'Family', step: 5, onDone: () {}, createCode: () async => throw Exception('x')),
          before: (WidgetTester t) => t.tap(find.text('Create invite code'))));
  state('Circles empty', (WidgetTester t, String f) => draw(t, f, CirclesScreen(service: _Circles(_family)..circles = <Circle>[])));
  state('Circles join', (WidgetTester t, String f) => draw(t, f, CirclesScreen(service: _Circles(_family)),
      before: (WidgetTester t) => t.tap(find.text('Join with a code'))));
  state('CircleTab switch', (WidgetTester t, String f) => draw(
      t,
      f,
      tabs(CircleTabScreen(
        members: ValueNotifier<List<Member>>(const <Member>[]),
        userId: ValueNotifier<String?>('me'),
        circleId: ValueNotifier<String?>('c1'),
        service: _Circles(_family),
      )),
      pushed: false,
      before: (WidgetTester t) => t.tap(find.text('Switch'))));
  state('CircleTab sharing', (WidgetTester t, String f) => draw(
      t,
      f,
      tabs(CircleTabScreen(
        members: ValueNotifier<List<Member>>(const <Member>[]),
        userId: ValueNotifier<String?>('me'),
        circleId: ValueNotifier<String?>('c1'),
        service: _Circles(_family),
      )),
      pushed: false,
      before: (WidgetTester t) => t.tap(find.text('Location sharing'))));
  state('CircleDetail manage', (WidgetTester t, String f) => draw(t, f, detail(),
      before: (WidgetTester t) => t.tap(find.byTooltip('Manage Sam'))));
  state('CircleDetail edit', (WidgetTester t, String f) => draw(t, f, detail(),
      before: (WidgetTester t) => t.tap(find.byTooltip('Edit circle name and icon'))));
  state('CircleDetail normal', (WidgetTester t, String f) => draw(
      t,
      f,
      CircleDetailScreen(
        circle: _Circles(_family).circles.first,
        service: _Circles(_family),
        e2ee: const CircleE2eeState(
            circleId: 'c1', mode: 'none', epoch: 0, rekeyRequired: false, members: <CircleE2eeMember>[]),
      )));
  state('Bubbles empty', (WidgetTester t, String f) => draw(t, f, BubblesScreen(service: FakeBubbleService())));
  state('EncryptionCircle normal', (WidgetTester t, String f) async {
    final _Keys k = await keys(t);
    await draw(t, f, EncryptionCircleScreen(circle: const Circle(id: kSchool, name: 'School run', role: 'member', sharingEnabled: true, memberCount: 2), service: k.alex),
        before: _turns);
  });
  state('EncryptionKeys setup', (WidgetTester t, String f) =>
      draw(t, f, EncryptionKeysScreen(service: _Keys().alex, circles: _PrivateCircles()), before: _turns));
  state('LinkDevice code', (WidgetTester t, String f) =>
      draw(t, f, LinkDeviceScreen(service: _Keys().alex, role: LinkRole.newPhone), before: (WidgetTester t) async {
        await t.tap(find.byKey(const Key('link-make-code')));
        await _turns(t);
      }));
  state('LinkDevice paste', (WidgetTester t, String f) =>
      draw(t, f, LinkDeviceScreen(service: _Keys().alex, role: LinkRole.existingPhone)));
  state('ViewerApproval code', (WidgetTester t, String f) async {
    final (_Keys k, String request) = await viewers(t);
    await draw(t, f, viewerScreen(k), before: (WidgetTester t) async {
      await _turns(t);
      await t.enterText(find.byKey(const Key('viewer-code')), request);
      await t.tap(find.text('Check this code'));
      await _turns(t);
      await t.tap(find.text('It matches: approve'));
      await _turns(t);
    });
  });
  state('Processing required', (WidgetTester t, String f) =>
      draw(t, f, ProcessingScreen(circle: private, controller: FakeProcessingController(snap(me: false, optOut: E2ee.optOutRequiredServer)))));
  state('Processing keep on phone', (WidgetTester t, String f) => draw(
      t, f, ProcessingScreen(circle: private, controller: FakeProcessingController(snap())),
      before: (WidgetTester t) async {
        await t.ensureVisible(find.text('Let the server process my data'));
        await t.pump();
        await t.tap(find.text('Let the server process my data'));
      }));
}

const String uAlex = '11111111-1111-4111-8111-111111111111';
// Ids whose colours are the mockups' sky and pink.
const String uSam = '22222215-2222-4222-8222-222222222222';
const String uJordan = '22222216-2222-4222-8222-222222222222';
const String kFamily = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const String kTrip = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const String kSchool = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';

/// Real crypto runs as plain futures: give them a few turns.
Future<void> _turns(WidgetTester t) async {
  for (int i = 0; i < 6; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

class _Service extends E2eeService {
  _Service({required super.api, required super.vault, required super.trust, required super.userIdProvider});
  bool skipAuto = false;
  bool lanes = false;
  @override
  Future<PendingReport> processPending(String circleId) async => skipAuto ? const PendingReport() : super.processPending(circleId);
  @override
  Future<bool> lanesOn(String circleId) async => lanes;
}

class _Keys {
  final FakeE2eeServer server = FakeE2eeServer();
  final MemoryVault vault = MemoryVault();
  final TrustStore trust = TrustStore(MemoryTrustKv());
  final Map<String, E2eeService> phones = <String, E2eeService>{};
  late final _Service alex = again();

  _Service again() => _Service(api: server.client(uAlex), vault: vault, trust: trust, userIdProvider: () async => uAlex);

  E2eeService phone(String user) => phones[user] = E2eeService(
      api: server.client(user), vault: MemoryVault(), trust: TrustStore(MemoryTrustKv()), userIdProvider: () async => user);
}

class _PrivateCircles extends FakeCircleService {
  _PrivateCircles() {
    circles = const <Circle>[
      Circle(id: kFamily, name: 'Family', role: 'admin', sharingEnabled: true, memberCount: 3, e2eeMode: 'private'),
      Circle(id: kTrip, name: 'Road trip', role: 'admin', sharingEnabled: true, memberCount: 2, e2eeMode: 'private'),
      Circle(id: kSchool, name: 'School run', role: 'member', sharingEnabled: true, memberCount: 2),
    ];
  }
}

/// Phone only in "Road trip".
class _PerCircle extends FakeProcessingController {
  _PerCircle(super.snap);
  @override
  Future<ProcessingSnapshot> load(String circleId, {bool force = false}) async {
    if (circleId != kTrip) return snap;
    final ProcessingSnapshot s = snap;
    return ProcessingSnapshot(
      circleId: circleId,
      isPrivate: true,
      policy: s.policy,
      status: LaneStatus.phoneOnly,
      iAmAdmin: true,
      members: const <ProcessingMember>[
        ProcessingMember(userId: 'me', name: 'Alex', lane: E2ee.linePhone, verified: true, isMe: true, isAdmin: true),
      ],
    );
  }
}

class _Security extends FakeSecurityApi {
  @override
  Future<List<ResettableMember>> listFamilyMembers() async => const <ResettableMember>[
        ResettableMember(id: 'me', name: 'Alex', role: 'admin'),
        ResettableMember(id: sam, name: 'Sam', role: 'member'),
        ResettableMember(id: jordan, name: 'Jordan', role: 'child'),
      ];
  @override
  Future<ResetCodeResult> issueMemberResetCode(String memberId, {bool sendSms = false}) async =>
      ResetCodeResult(code: 'R7K2M9QX', expiresAt: DateTime(2026, 12, 26, 15, 10), smsSent: false);
}
