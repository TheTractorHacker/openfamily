// People who joined a circle by invite have no family: GET /family answers 404 for them.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/place.dart';
import 'package:openfamily/screens/app_shell.dart';
import 'package:openfamily/screens/create_or_join_circle_screen.dart';
import 'package:openfamily/screens/invite_screen.dart';
import 'package:openfamily/screens/join_circle_screen.dart';
import 'package:openfamily/screens/permissions_screen.dart';
import 'package:openfamily/screens/place_picker_screen.dart';
import 'package:openfamily/services/circle_service.dart';
import 'package:openfamily/services/join_service.dart';
import 'package:openfamily/services/member_edit_service.dart';
import 'package:openfamily/services/place_audience.dart';
import 'package:openfamily/widgets/ds/ds.dart';

import '../support/scripted_server.dart';

Circle _circle(String id, String name, {bool primary = false, String role = 'admin', DateTime? expiresAt}) => Circle(
      id: id,
      name: name,
      role: role,
      sharingEnabled: true,
      memberCount: 2,
      isPrimary: primary,
      expiresAt: expiresAt,
    );

Map<String, Object> _row(String id, String name, {String role = 'admin', bool primary = false}) => <String, Object>{
      'id': id,
      'name': name,
      'role': role,
      'sharing_enabled': true,
      'member_count': 2,
      'is_primary': primary,
    };

const Map<String, Object> _family = <String, Object>{'id': 'f1', 'name': 'Family', 'role': 'admin', 'user_id': 'me'};

void main() {
  late ScriptedServer server;

  void grantPermissions(WidgetTester t) {
    const MethodChannel channel = MethodChannel('flutter.baseflow.com/permissions/methods');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (MethodCall call) async => call.method == 'requestPermissions'
            ? <Object?, int>{for (final Object? id in call.arguments as List<dynamic>) id: 1}
            : 1);
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  }

  /// The map that opens at the end of onboarding reaches for these plugins.
  void quietMapPlugins(WidgetTester t) {
    for (final String name in <String>['dev.fluttercommunity.plus/connectivity_status', 'app.yukams/locator_plugin']) {
      final MethodChannel channel = MethodChannel(name);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    }
  }

  setUp(() async {
    server = ScriptedServer();
    await server.install();
    CircleService.instance = ApiCircleService();
  });

  group('joining by code', () {
    test('uses the circle invite, also for someone who has a family', () async {
      server.answers['GET /family'] = (200, _family);
      server.answers['POST /circles/join'] = (200, <String, Object>{'circle_id': 'c9'});
      expect(await server.run(() => JoinService.join('ABCD2345')), JoinOutcome.joined);
      expect(server.requests, <String>['POST /circles/join']);
      expect((server.bodies.single! as Map<String, dynamic>)['code'], 'ABCD2345');
    });

    test('a circle the person is already in is not a failure', () async {
      server.answers['POST /circles/join'] = (409, <String, Object>{'error': 'already a member of this circle'});
      expect(await server.run(() => JoinService.join('ABCD2345')), JoinOutcome.alreadyMember);
    });

    test('the circle limit and a bad code stay refused', () async {
      server.answers['POST /circles/join'] = (409, <String, Object>{'error': 'circle limit reached'});
      await expectLater(server.run(() => JoinService.join('ABCD2345')), throwsA(isA<CircleException>()));
      server.answers['POST /circles/join'] = (400, <String, Object>{'error': 'invalid invite code'});
      await expectLater(
        server.run(() => JoinService.join('ABCD2345')),
        throwsA(isA<CircleException>()
            .having((CircleException e) => e.message, 'message', contains('That code isn\'t valid'))),
      );
    });

    Future<void> join(WidgetTester t) async {
      await t.pumpWidget(const MaterialApp(home: JoinCircleScreen()));
      await t.pump();
      await t.enterText(find.byType(TextField), 'ABCD2345');
      await t.tap(find.widgetWithText(DsBusyButton, 'Join'));
      await settleReal(t);
    }

    testWidgets('the screen says the circle was joined', (WidgetTester t) async {
      server.answers['POST /circles/join'] = (200, <String, Object>{'circle_id': 'c9'});
      await server.run(() async {
        await join(t);
        expect(find.text('Circle joined'), findsOneWidget);
        await closeScreen(t);
      });
    });

    testWidgets('the screen shows a refusal and does not claim success', (WidgetTester t) async {
      server.answers['POST /circles/join'] = (400, <String, Object>{'error': 'invalid invite code'});
      await server.run(() async {
        await join(t);
        expect(find.text('Circle joined'), findsNothing);
        expect(find.textContaining('That code isn\'t valid'), findsOneWidget);
        await closeScreen(t);
      });
    });
  });

  group('after the permissions step', () {
    Future<void> finish(WidgetTester t) async {
      grantPermissions(t);
      await t.pumpWidget(const MaterialApp(home: PermissionsScreen()));
      await t.pump();
      for (int i = 0; i < 5 && find.byType(PermissionsScreen).evaluate().isNotEmpty; i++) {
        await t.tap(find.byType(DsBusyButton));
        await settleReal(t, rounds: 12);
        if (find.byType(AppShell).evaluate().isNotEmpty) break;
      }
    }

    testWidgets('someone who joined by a circle invite goes to the map', (WidgetTester t) async {
      quietMapPlugins(t);
      server.answers['GET /circles'] = (200, <Object>[_row('c1', 'Book club', role: 'member')]);
      await server.run(() async {
        await finish(t);
        expect(find.byType(CreateOrJoinCircleScreen), findsNothing);
        expect(find.byType(AppShell), findsOneWidget);
        await closeScreen(t);
        await t.pump(const Duration(minutes: 1));
      });
    });

    testWidgets('someone in no circle is asked to create or join one', (WidgetTester t) async {
      server.answers['GET /circles'] = (200, <Object>[]);
      await server.run(() async {
        await finish(t);
        expect(find.byType(CreateOrJoinCircleScreen), findsOneWidget);
        await closeScreen(t);
      });
    });
  });

  group('inviting without a named circle', () {
    Future<void> invite(WidgetTester t, {String? circleName}) async {
      await t.pumpWidget(MaterialApp(home: InviteScreen(circleName: circleName)));
      await t.pump();
      await t.tap(find.text('Create invite code'));
      await settleReal(t);
    }

    const Map<String, Object> code = <String, Object>{
      'id': 'i', 'code': 'WXYZ6789', 'role': 'member', 'max_uses': 5, 'uses': 0, //
    };

    testWidgets('the only circle is used', (WidgetTester t) async {
      server.answers['GET /circles'] = (200, <Object>[_row('c1', 'Book club')]);
      server.answers['POST /circles/c1/invites'] = (200, code);
      await server.run(() async {
        await invite(t);
        expect(find.text('WXYZ6789'), findsWidgets);
        expect(find.text('Invite to Book club'), findsOneWidget);
        await closeScreen(t);
      });
    });

    testWidgets('with several the person chooses, among those they run', (WidgetTester t) async {
      server.answers['GET /circles'] = (200, <Object>[
        _row('c1', 'Book club'),
        _row('c2', 'Hikers'),
        _row('c3', 'Neighbours', role: 'member'),
      ]);
      server.answers['POST /circles/c2/invites'] = (200, code);
      await server.run(() async {
        await invite(t);
        expect(find.text('Invite to which circle?'), findsOneWidget);
        expect(find.text('Neighbours'), findsNothing);
        expect(server.requests.where((String r) => r.startsWith('POST')), isEmpty);
        await t.tap(find.text('Hikers'));
        await settleReal(t);
        expect(find.text('WXYZ6789'), findsWidgets);
        expect(server.requests, contains('POST /circles/c2/invites'));
        await closeScreen(t);
      });
    });

    testWidgets('a member who is no admin is told so, and no code is asked for', (WidgetTester t) async {
      server.answers['GET /circles'] = (200, <Object>[_row('c1', 'Book club', role: 'member')]);
      await server.run(() async {
        await invite(t);
        expect(find.textContaining('Only a circle admin can create invite codes'), findsOneWidget);
        expect(server.requests.where((String r) => r.startsWith('POST')), isEmpty);
        await closeScreen(t);
      });
    });

    testWidgets('without any circle the reason is shown', (WidgetTester t) async {
      server.answers['GET /circles'] = (200, <Object>[]);
      await server.run(() async {
        await invite(t);
        expect(find.textContaining('You are not in a circle yet'), findsOneWidget);
        await closeScreen(t);
      });
    });
  });

  group('places', () {
    test('who a place can be shared with', () {
      final PlaceAudience none = PlaceAudience(<Circle>[_circle('a', 'A'), _circle('b', 'B')]);
      expect(none.hasFamily, isFalse);
      expect(none.preselected, isNull, reason: 'never a guess among several');
      expect(PlaceAudience(<Circle>[_circle('a', 'A')]).preselected?.id, 'a');
      final PlaceAudience fam = PlaceAudience(<Circle>[_circle('f', 'F', primary: true), _circle('a', 'A')]);
      expect(fam.hasFamily, isTrue);
      expect(fam.preselected, isNull);
      expect(fam.circles.single.id, 'a');
      expect(
        PlaceAudience(<Circle>[_circle('old', 'Old', expiresAt: DateTime(2020))]).circles,
        isEmpty,
      );
    });

    Future<Place? Function()> openPicker(WidgetTester t, List<Circle> circles) async {
      Place? saved;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (BuildContext c) => TextButton(
            onPressed: () async => saved = await Navigator.of(c).push<Place>(MaterialPageRoute<Place>(
              builder: (_) => PlacePickerScreen(
                placeName: 'Cabin',
                icon: Icons.place_outlined,
                circleLoader: () async => circles,
              ),
            )),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      return () => saved;
    }

    Future<void> save(WidgetTester t) async {
      await t.ensureVisible(find.text('Save place'));
      await t.tap(find.text('Save place'));
      await t.pumpAndSettle();
    }

    testWidgets('without a family the only circle is chosen and "Whole family" is not offered', (WidgetTester t) async {
      final Place? Function() saved = await openPicker(t, <Circle>[_circle('c1', 'Book club')]);
      expect(find.text('Whole family'), findsNothing);
      await save(t);
      expect(saved()?.circleId, 'c1');
    });

    testWidgets('without a family and with several circles the person must choose', (WidgetTester t) async {
      final Place? Function() saved =
          await openPicker(t, <Circle>[_circle('c1', 'Book club'), _circle('c2', 'Hikers')]);
      expect(find.text('Whole family'), findsNothing);
      await save(t);
      expect(saved(), isNull);
      expect(find.text('Choose who to share this place with first.'), findsOneWidget);
      await t.ensureVisible(find.text('Choose a circle'));
      await t.tap(find.text('Choose a circle'));
      await t.pumpAndSettle();
      expect(find.text('Whole family'), findsNothing);
      await t.tap(find.text('Hikers').last);
      await t.pumpAndSettle();
      await save(t);
      expect(saved()?.circleId, 'c2');
    });
  });

  group('editing a member', () {
    Future<bool> mayEdit(String id, {String role = 'admin', required List<Object> members}) async {
      server.answers['GET /family'] = (200, <String, Object>{..._family, 'role': role});
      server.answers['GET /family/members'] = (200, members);
      return (await server.run(() => const ApiMemberEditService().loadAdminView(id))).isAdmin;
    }

    test('offered for a plain member of the family, with their number', () async {
      server.answers['GET /family'] = (200, _family);
      server.answers['GET /family/members'] =
          (200, <Object>[<String, Object>{'id': 'u2', 'role': 'member', 'phone': '+15550100'}]);
      final MemberAdminView v = await server.run(() => const ApiMemberEditService().loadAdminView('u2'));
      expect(v.isAdmin, isTrue);
      expect(v.phone, '+15550100');
    });

    test('not offered for someone who only shares a circle', () async {
      expect(await mayEdit('u7', members: <Object>[<String, Object>{'id': 'u2', 'role': 'member'}]), isFalse);
    });

    test('not offered for another admin, but for oneself', () async {
      final List<Object> members = <Object>[
        <String, Object>{'id': 'me', 'role': 'admin'},
        <String, Object>{'id': 'u3', 'role': 'admin'},
      ];
      expect(await mayEdit('u3', members: members), isFalse);
      expect(await mayEdit('me', members: members), isTrue);
    });

    test('the server\'s own answer wins when it gives one', () async {
      final List<Object> members = <Object>[
        <String, Object>{'id': 'u2', 'role': 'member', 'can_edit': false},
        <String, Object>{'id': 'u3', 'role': 'admin', 'can_edit': true},
      ];
      expect(await mayEdit('u2', members: members), isFalse);
      expect(await mayEdit('u3', members: members), isTrue);
    });

    test('never offered to a member who is no admin', () async {
      expect(
        await mayEdit('u2', role: 'member', members: <Object>[<String, Object>{'id': 'u2', 'role': 'member'}]),
        isFalse,
      );
    });
  });
}
