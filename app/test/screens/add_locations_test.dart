// "Add locations" at the end of onboarding, for someone who joined a circle by invite: GET /family answers 404.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:openfamily/models/place.dart';
import 'package:openfamily/screens/add_locations_screen.dart';
import 'package:openfamily/screens/place_picker_screen.dart';

import '../support/scripted_server.dart';

void main() {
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

  testWidgets('adding places turns on their alerts without asking for a family', (WidgetTester t) async {
    final ScriptedServer server = ScriptedServer();
    await server.install();
    grantPermissions(t);
    quietMapPlugins(t);
    server.answers['GET /api/profile'] = (200, <String, Object>{'id': 'me', 'name': 'Alex'});
    server.answers['POST /family/places'] = (200, <String, Object>{
      'id': 'p9', 'name': 'Home', 'type': 'home', 'lat': 1, 'lon': 2, 'radius_meters': 150, //
    });
    await server.run(() async {
      await t.pumpWidget(const MaterialApp(home: AddLocationsScreen()));
      await t.pump();
      await t.tap(find.text('Add').first);
      await settleReal(t);
      Navigator.of(t.element(find.byType(PlacePickerScreen))).pop(const Place(
        id: 'local', name: 'Home', icon: Icons.home, address: '', position: LatLng(1, 2), radiusMeters: 150, type: 'home', alertsOn: true, //
      ));
      await settleReal(t);
      server.requests.clear();
      server.bodies.clear();
      await t.tap(find.text('Continue'));
      await settleReal(t);
      final int geofence = server.requests.indexWhere((String r) => r.startsWith('POST') && r.contains('geofence'));
      expect(geofence, isNonNegative, reason: '${server.requests}');
      expect(server.bodies[geofence].toString(), contains('me'));
      expect(server.requests.sublist(0, geofence), isNot(contains('GET /family')));
      await closeScreen(t);
      await t.pump(const Duration(minutes: 1));
    });
  });
}
