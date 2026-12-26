import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/screens/driving_detection_screen.dart';
import 'package:openfamily/services/driving/crash_switch.dart';
import 'package:openfamily/services/driving/driving_settings.dart';
import 'package:openfamily/services/driving/driving_event_outbox.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_sensor_events_api.dart';

Future<void> pump(WidgetTester t, FakeSensorEventsApi api, {TellServerCrash? tellCrash}) async {
  // The outbox lock is a static future; one created in another test's fake
  // zone would never complete here.
  DrivingEventOutbox.resetLockForTest();
  await t.pumpWidget(MaterialApp(home: DrivingDetectionScreen(api: api, tellServerCrash: tellCrash)));
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('defaults to ON with a plain-words privacy explanation',
      (WidgetTester t) async {
    await pump(t, FakeSensorEventsApi());
    expect(find.text('On: checking only while you drive'), findsOneWidget);
    expect(find.textContaining('On by default'), findsOneWidget);
    expect(find.textContaining('Raw readings'), findsOneWidget);
    expect(await DrivingSettings.sensorEnabled(), isTrue);
    expect(await DrivingSettings.phoneUseEnabled(), isFalse,
        reason: 'screen activity stays off by default');
  });

  testWidgets('an explicit off shows as off; turning on tells the server',
      (WidgetTester t) async {
    SharedPreferences.setMockInitialValues(
        <String, Object>{DrivingSettings.sensorKey: false});
    final FakeSensorEventsApi api = FakeSensorEventsApi();
    await pump(t, api);
    expect(find.text('Off: nothing is recorded'), findsOneWidget);
    await t.tap(find.text('Detect hard braking and acceleration'));
    await t.pumpAndSettle();
    expect(api.flags, <bool>[true]);
    expect(await DrivingSettings.sensorEnabled(), isTrue);
    expect(await DrivingSettings.serverSynced(), isTrue);
    expect(find.text('On: checking only while you drive'), findsOneWidget);
  });

  testWidgets('turning off stops locally at once and tells the server',
      (WidgetTester t) async {
    final FakeSensorEventsApi api = FakeSensorEventsApi();
    await pump(t, api);
    await t.tap(find.text('Detect hard braking and acceleration'));
    await t.pumpAndSettle();
    expect(api.flags, <bool>[false]);
    expect(await DrivingSettings.sensorEnabled(), isFalse);
    expect(find.text('Off: nothing is recorded'), findsOneWidget);
  });

  testWidgets('off while the server is unreachable stays off and retries later',
      (WidgetTester t) async {
    final FakeSensorEventsApi api = FakeSensorEventsApi()..offline = true;
    await pump(t, api);
    await t.tap(find.text('Detect hard braking and acceleration'));
    await t.pumpAndSettle();
    expect(await DrivingSettings.sensorEnabled(), isFalse);
    expect(await DrivingSettings.serverSynced(), isFalse);
    expect(find.textContaining('as soon as it can'), findsOneWidget);
  });

  testWidgets('server failure while turning on leaves it off and explains',
      (WidgetTester t) async {
    SharedPreferences.setMockInitialValues(
        <String, Object>{DrivingSettings.sensorKey: false});
    final FakeSensorEventsApi api = FakeSensorEventsApi()..offline = true;
    await pump(t, api);
    await t.tap(find.text('Detect hard braking and acceleration'));
    await t.pumpAndSettle();
    expect(await DrivingSettings.sensorEnabled(), isFalse);
    expect(find.textContaining('stays off'), findsOneWidget);
  });

  testWidgets('phone-use switch needs the main switch and turning off clears it',
      (WidgetTester t) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      DrivingSettings.sensorKey: true,
      DrivingSettings.phoneUseKey: true,
    });
    final FakeSensorEventsApi api = FakeSensorEventsApi();
    await pump(t, api);
    await t.tap(find.text('Detect hard braking and acceleration'));
    await t.pumpAndSettle();
    expect(api.flags, <bool>[false]);
    expect(await DrivingSettings.phoneUseEnabled(), isFalse);
  });

  testWidgets('phone-use switch sends phone_use_enabled and resyncs on change',
      (WidgetTester t) async {
    t.view.physicalSize = const Size(800, 3200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final FakeSensorEventsApi api = FakeSensorEventsApi();
    await pump(t, api);
    await t.tap(find.text('Detect phone use while driving'));
    await t.pumpAndSettle();
    expect(api.phoneFlags, <bool>[true]);
    expect(api.flags, <bool>[true]);
    expect(await DrivingSettings.phoneUseEnabled(), isTrue);
    await t.tap(find.text('Detect phone use while driving'));
    await t.pumpAndSettle();
    expect(api.phoneFlags, <bool>[true, false]);
    expect(await DrivingSettings.phoneUseEnabled(), isFalse);
  });

  testWidgets('phone use stays off when the server cannot be told',
      (WidgetTester t) async {
    t.view.physicalSize = const Size(800, 3200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final FakeSensorEventsApi api = FakeSensorEventsApi()..offline = true;
    await pump(t, api);
    await t.tap(find.text('Detect phone use while driving'));
    await t.pumpAndSettle();
    expect(await DrivingSettings.phoneUseEnabled(), isFalse);
    expect(find.textContaining('phone use stays off'), findsOneWidget);
  });

  Future<void> tapCrash(WidgetTester t) async {
    await t.tap(find.text('Detect possible crashes'));
    await t.pumpAndSettle();
  }

  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(800, 3200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('the crash switch tells the server too: server first on, phone first off', (WidgetTester t) async {
    tall(t);
    final List<(bool, bool)> told = <(bool, bool)>[];
    await pump(t, FakeSensorEventsApi(),
        tellCrash: (bool v) async => told.add((v, await DrivingSettings.crashEnabled())));
    await tapCrash(t);
    expect(told, <(bool, bool)>[(true, false)]);
    expect(await DrivingSettings.crashEnabled(), isTrue);
    await tapCrash(t);
    expect(told.last, (false, false), reason: 'this phone had already stopped when the server was told');
    expect(await DrivingSettings.crashEnabled(), isFalse);
  });

  testWidgets('crash detection off without the server stops this phone and says the server still checks',
      (WidgetTester t) async {
    tall(t);
    SharedPreferences.setMockInitialValues(<String, Object>{DrivingSettings.crashKey: true});
    await pump(t, FakeSensorEventsApi(), tellCrash: (_) async => throw Exception('offline'));
    await tapCrash(t);
    expect(await DrivingSettings.crashEnabled(), isFalse);
    expect(find.textContaining('the server could not be told and still checks'), findsOneWidget);
  });

  testWidgets('crash detection stays off when the server cannot be told', (WidgetTester t) async {
    tall(t);
    await pump(t, FakeSensorEventsApi(), tellCrash: (_) async => throw Exception('offline'));
    await tapCrash(t);
    expect(await DrivingSettings.crashEnabled(), isFalse);
    expect(find.textContaining('crash detection stays off on this phone'), findsOneWidget);
  });
}
