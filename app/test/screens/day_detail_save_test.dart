// Saving a stop as a place, for people with and without a family (a primary circle).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/screens/day_detail_screen.dart';
import 'package:openfamily/services/circle_service.dart';
import 'package:openfamily/services/e2ee/e2ee_api.dart';
import 'package:openfamily/services/e2ee/e2ee_app.dart';
import 'package:openfamily/services/e2ee/private_channel.dart';
import 'package:openfamily/services/e2ee/private_runtime.dart';
import 'package:openfamily/services/history_service.dart';

import '../support/scripted_server.dart';

class _Tiles extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates c, TileLayer o) => MemoryImage(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
}

Map<String, Object> _row(String id, String name, {bool primary = false}) => <String, Object>{
      'id': id, 'name': name, 'role': 'member', 'sharing_enabled': true, 'member_count': 2, 'is_primary': primary, //
    };

void main() {
  final DateTime day = DateTime(2026, 11, 5);

  Future<void> openSave(WidgetTester t) async {
    CircleService.instance = ApiCircleService();
    await t.pumpWidget(MaterialApp(
      home: DayDetailScreen(
        member: const Member(
            id: 'me', name: 'Alex', position: LatLng(1, 2), status: MemberStatus.normal, batteryPercent: 50, address: ''),
        today: day,
        tileProvider: _Tiles(),
        canManageLoader: () async => true,
        loader: (String id, DateTime d) async => MemberHistory(
          userId: id,
          from: d,
          to: d,
          trail: const <HistoryTrailPoint>[],
          visits: <HistoryVisit>[
            HistoryVisit(
              arrivedAt: d.add(const Duration(hours: 8)),
              departedAt: d.add(const Duration(hours: 9)),
              position: const LatLng(1, 2),
              placeName: 'Library',
              kind: 'stop',
            ),
          ],
        ),
      ),
    ));
    await settleReal(t);
    await t.scrollUntilVisible(find.byTooltip('Save as place'), 100, scrollable: find.byType(Scrollable).first);
    await t.tap(find.byTooltip('Save as place'));
    await settleReal(t);
  }

  Future<ScriptedServer> serve(List<Object> circles) async {
    final ScriptedServer s = ScriptedServer();
    await s.install();
    // A fresh one per test: the shared one keeps futures of the test that first used it.
    PrivateRuntime.override = PrivateRuntime(service: E2eeApp.service, api: const ApiE2eeApi(), kv: MemoryKv());
    addTearDown(() => PrivateRuntime.override = null);
    s.answers['GET /circles'] = (200, circles);
    s.answers['POST /family/places'] = (200, <String, Object>{
      'id': 'p9', 'name': 'Library', 'type': 'custom', 'lat': 1, 'lon': 2, 'radius_meters': 150, //
    });
    return s;
  }

  Map<String, dynamic>? sent(ScriptedServer s) {
    final int i = s.requests.indexOf('POST /family/places');
    return i < 0 ? null : s.bodies[i] as Map<String, dynamic>;
  }

  testWidgets('without a family the stop goes to the only circle', (WidgetTester t) async {
    final ScriptedServer s = await serve(<Object>[_row('c1', 'Book club')]);
    await s.run(() async {
      await openSave(t);
      expect(find.text('Whole family'), findsNothing);
      await t.tap(find.text('Save'));
      await settleReal(t);
      expect(sent(s)?['circle_id'], 'c1');
      expect(find.text('Library saved for Book club'), findsOneWidget);
      await closeScreen(t);
    });
  });

  testWidgets('without a family and with several circles nothing is saved until one is chosen', (WidgetTester t) async {
    final ScriptedServer s = await serve(<Object>[_row('c1', 'Book club'), _row('c2', 'Hikers')]);
    await s.run(() async {
      await openSave(t);
      await t.tap(find.text('Save'));
      await settleReal(t);
      expect(sent(s), isNull);
      expect(find.text('Choose a circle first.'), findsOneWidget);
      await closeScreen(t);
    });
  });

  testWidgets('with a family it is saved for the family as before', (WidgetTester t) async {
    final ScriptedServer s = await serve(<Object>[_row('f', 'Family', primary: true)]);
    await s.run(() async {
      await openSave(t);
      expect(find.byKey(const ValueKey<String>('share-with')), findsNothing);
      await t.tap(find.text('Save'));
      await settleReal(t);
      expect(sent(s), isNotNull);
      expect(sent(s)!.containsKey('circle_id'), isFalse);
      expect(find.text('Library saved for the family'), findsOneWidget);
      await closeScreen(t);
    });
  });
}
