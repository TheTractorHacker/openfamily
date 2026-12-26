import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/screens/chat_screen.dart';
import 'package:openfamily/screens/circle_tab_screen.dart';
import 'package:openfamily/screens/invite_screen.dart';
import 'package:openfamily/services/circle_selection.dart';
import 'package:openfamily/services/circle_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'circles_screens_test.dart' show FakeCircleService;

const Circle _primary = Circle(id: 'p', name: 'Family', role: 'admin', sharingEnabled: true, memberCount: 3, isPrimary: true);
const Circle _trip = Circle(id: 't', name: 'Road trip', role: 'admin', sharingEnabled: true, memberCount: 2);

class _Slow extends FakeCircleService {
  @override
  Future<List<Circle>> listCircles() => Future<List<Circle>>.delayed(const Duration(minutes: 1), () => circles);
}

/// The Circle tab with [chosen] on the map; the invite button's page, without opening it for real.
Future<InviteScreen> _invite(WidgetTester t, FakeCircleService svc, String? chosen) async {
  await _open(t, svc, chosen);
  await t.tap(find.bySemanticsLabel('Invite people'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  final InviteScreen page = t.widget<InviteScreen>(find.byType(InviteScreen));
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2));
  return page;
}

Future<void> _open(WidgetTester t, FakeCircleService svc, String? chosen) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  await t.pumpWidget(MaterialApp(
    home: CircleTabScreen(
      members: ValueNotifier<List<Member>>(const <Member>[]),
      userId: ValueNotifier<String?>('me'),
      circleId: ValueNotifier<String?>(chosen),
      service: svc,
    ),
  ));
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  FakeCircleService loaded() => FakeCircleService()..circles = <Circle>[_primary, _trip];

  group('an invite is for the circle on the map, never silently for the primary one', () {
    testWidgets('loaded', (WidgetTester t) async {
      final InviteScreen page = await _invite(t, loaded(), 't');
      expect((page.circleId, page.circleName), ('t', 'Road trip'));
    });
    testWidgets('still loading', (WidgetTester t) async {
      expect((await _invite(t, _Slow(), 't')).circleId, 't');
    });
    testWidgets('failed to load', (WidgetTester t) async {
      final FakeCircleService svc = loaded()..listError = const CircleException('nope', status: 500);
      expect((await _invite(t, svc, 't')).circleId, 't');
    });
    testWidgets('a list that lacks it', (WidgetTester t) async {
      final InviteScreen page = await _invite(t, loaded()..circles = <Circle>[_primary], 't');
      expect((page.circleId, page.circleName), ('t', null));
    });
    testWidgets('the primary circle and "All circles" use the endpoint of the primary one', (WidgetTester t) async {
      expect((await _invite(t, loaded(), 'p')).circleId, isNull);
      expect((await _invite(t, loaded(), kAllCircles)).circleId, isNull);
      expect((await _invite(t, loaded(), null)).circleId, isNull);
    });
  });

  testWidgets('chat and the sharing row do not fall back to another circle either', (WidgetTester t) async {
    await _open(t, loaded()..circles = <Circle>[_primary], 't');
    expect(find.text('Family'), findsNothing);
    await t.tap(find.text('Chat'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(ChatScreen), findsNothing);
    expect(find.textContaining('Could not find this circle'), findsOneWidget);
    await t.tap(find.text('Location sharing'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Sharing with'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 1));
  });
}
