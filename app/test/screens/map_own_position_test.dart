// Where the home map sits on a cold start and after coming back to the app.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:openfamily/screens/map_screen.dart';
import 'package:openfamily/services/map_start_camera.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const LatLng _work = LatLng(40.0, -100.0);
const LatLng _home = LatLng(40.2, -100.2);
const LatLng _shop = LatLng(40.4, -100.4);

/// The phone's location plugin. [current] null: no fix (indoors).
class _Gps {
  ({LatLng p, DateTime at})? lastKnown;
  ({LatLng p, DateTime at})? current;
  bool lastKnownHangs = false;
  int currentCalls = 0;

  static Map<String, dynamic>? _pos(({LatLng p, DateTime at})? f) => f == null
      ? null
      : <String, dynamic>{
          'latitude': f.p.latitude,
          'longitude': f.p.longitude,
          'timestamp': f.at.millisecondsSinceEpoch,
          'accuracy': 10.0,
        };

  Future<Object?> call(MethodCall c) async {
    switch (c.method) {
      case 'checkPermission':
        return 3; // always
      case 'isLocationServiceEnabled':
        return true;
      case 'getLastKnownPosition':
        if (lastKnownHangs) return Completer<Object?>().future;
        return _pos(lastKnown);
      case 'getCurrentPosition':
        currentCalls++;
        if (current == null) throw PlatformException(code: 'TIMEOUT');
        return _pos(current);
    }
    return null;
  }
}

void main() {
  late _Gps gps;
  late DateTime now;

  setUp(() async {
    now = DateTime.now();
    gps = _Gps();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), gps.call);
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    // Sharing off: these tests are about the camera, not about reporting.
    SharedPreferences.setMockInitialValues(<String, Object>{'location_sharing_enabled': false});
    OwnPositionCache.debugReset();
    await OwnPositionCache.save(_work, at: now.subtract(const Duration(hours: 9)));
  });

  Future<void> settle(WidgetTester tester, [int seconds = 2]) async {
    for (int i = 0; i < seconds * 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Every map tile is one transparent pixel; every other request fails.
  final http.Client network = MockClient((http.Request r) async => r.url.path.endsWith('.png')
      ? http.Response.bytes(
          base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='),
          200)
      : http.Response('{}', 503));

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: MapScreen(now: () => now, placesLoader: () async => const []),
      ));
      await settle(tester);
    }, () => network);
  }

  Future<void> away(WidgetTester tester, Duration d, {Future<void> Function()? whileAway}) async {
    for (final AppLifecycleState s in <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await whileAway?.call();
    now = now.add(d);
    for (final AppLifecycleState s in <AppLifecycleState>[
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Let the bounded waits of the resume work (diagnostics, requests) run out.
    for (int i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 10));
    }
  }

  LatLng centre(WidgetTester tester) =>
      tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!.camera.center;
  // The sheet shifts the centre a little; the test places are 20 km apart.
  Matcher near(LatLng p) => predicate<LatLng>(
      (LatLng c) => const Distance().as(LengthUnit.Meter, c, p) < 3000, 'near $p');

  testWidgets('without a GPS fix the phone\'s newer last known position replaces the remembered one',
      (WidgetTester tester) async {
    gps.lastKnown = (p: _home, at: now.subtract(const Duration(minutes: 20)));
    await open(tester);
    expect(centre(tester), near(_home));
    await close(tester);
  });

  testWidgets('an older last known position does not move the map', (WidgetTester tester) async {
    gps.lastKnown = (p: _home, at: now.subtract(const Duration(hours: 20)));
    await open(tester);
    expect(centre(tester), near(_work));
    await close(tester);
  });

  testWidgets('coming back after a long absence re-centres once', (WidgetTester tester) async {
    gps.current = (p: _work, at: now);
    await open(tester);
    expect(centre(tester), near(_work));
    gps.current = (p: _home, at: now.add(const Duration(minutes: 30)));
    await away(tester, const Duration(minutes: 30));
    await settle(tester);
    expect(centre(tester), near(_home));
    // A short trip away right after: nothing moves any more.
    gps.current = (p: _shop, at: now.add(const Duration(seconds: 20)));
    await away(tester, const Duration(seconds: 20));
    await settle(tester);
    expect(centre(tester), near(_home));
    await close(tester);
  });

  testWidgets('without a fix the re-centre uses the last known position after a short wait',
      (WidgetTester tester) async {
    gps.current = (p: _work, at: now);
    await open(tester);
    gps.current = null;
    gps.lastKnown = (p: _home, at: now.add(const Duration(minutes: 20)));
    await away(tester, const Duration(minutes: 30));
    await settle(tester, 5);
    expect(centre(tester), near(_home));
    await close(tester);
  });

  testWidgets('leaving again at once does not lose the re-centre', (WidgetTester tester) async {
    gps.current = (p: _work, at: now);
    await open(tester);
    gps.current = (p: _home, at: now.add(const Duration(minutes: 30)));
    await away(tester, const Duration(minutes: 30));
    // The phone goes away again before the fix was asked for.
    await away(tester, const Duration(seconds: 5), whileAway: () => tester.pump(const Duration(milliseconds: 100)));
    await settle(tester);
    expect(centre(tester), near(_home));
    await close(tester);
  });

  testWidgets('a last known position that never answers does not hold up the fresh fix',
      (WidgetTester tester) async {
    gps.lastKnownHangs = true;
    gps.current = (p: _home, at: now);
    await open(tester);
    await settle(tester);
    expect(centre(tester), near(_home));
    await close(tester);
  });

  testWidgets('a short absence asks for nothing and moves nothing', (WidgetTester tester) async {
    await open(tester);
    final int calls = gps.currentCalls;
    gps.current = (p: _home, at: now.add(const Duration(seconds: 30)));
    await away(tester, const Duration(seconds: 30));
    await settle(tester);
    expect(gps.currentCalls, calls);
    expect(centre(tester), near(_work));
    await close(tester);
  });

  testWidgets('a map the user moved stays where it is after coming back', (WidgetTester tester) async {
    await open(tester);
    final LatLng atStart = centre(tester);
    await tester.dragFrom(const Offset(200, 250), const Offset(120, 60));
    await settle(tester);
    final LatLng left = centre(tester);
    expect(const Distance().as(LengthUnit.Meter, left, atStart), greaterThan(100), reason: 'the drag moved it');
    gps.lastKnown = (p: _shop, at: now.add(const Duration(minutes: 29)));
    gps.current = (p: _home, at: now.add(const Duration(minutes: 30)));
    await away(tester, const Duration(minutes: 30));
    await settle(tester, 5);
    expect(centre(tester), left);
    await close(tester);
  });
}
