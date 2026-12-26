import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/screens/crash_reports_screen.dart';
import 'package:openfamily/services/driving/crash_switch.dart';
import 'package:openfamily/services/driving/driving_settings.dart';
import 'package:openfamily/services/platform_features.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  /// [server]: whether the server's check runs; null is an older server, which only tells its switch (on).
  Future<void> pump(WidgetTester t, Map<String, Object> prefs, {bool? server = true, TellServerCrash? tell}) async {
    SharedPreferences.setMockInitialValues(prefs);
    await t.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: CrashReportsScreen(
        loader: () async => <String, dynamic>{
          'crashes': <dynamic>[],
          'detection_enabled': server ?? true,
          if (server != null) 'server_checks': server,
        },
        tellServer: tell,
      ),
    ));
    await t.pumpAndSettle();
  }

  const String off = 'Off: crashes are not detected or shared';

  bool switchOn(WidgetTester t) => t.widget<DsToggleRow>(find.byType(DsToggleRow)).value;
  Future<void> tapSwitch(WidgetTester t) async {
    await t.tap(find.text('Crash detection'));
    await t.pumpAndSettle();
  }

  testWidgets('says on when the server and this phone are both on', (WidgetTester t) async {
    await pump(t, <String, Object>{DrivingSettings.crashKey: true});
    expect(find.text(off), findsNothing);
    expect(find.textContaining('your phone detects'), findsOneWidget);
    expect(switchOn(t), isTrue);
  });

  testWidgets('never says off while only the server still checks', (WidgetTester t) async {
    await pump(t, <String, Object>{});
    expect(find.text(off), findsNothing);
    expect(find.textContaining('This phone is not watching, but the server still checks'), findsOneWidget);
    expect(switchOn(t), isTrue);
  });

  testWidgets('never says off while only this phone still watches', (WidgetTester t) async {
    await pump(t, <String, Object>{DrivingSettings.crashKey: true}, server: false);
    expect(find.text(off), findsNothing);
    expect(find.textContaining('this phone still watches'), findsOneWidget);
    expect(switchOn(t), isTrue);
  });

  testWidgets('says off when neither looks for crashes', (WidgetTester t) async {
    await pump(t, <String, Object>{}, server: false);
    expect(find.text(off), findsOneWidget);
    expect(switchOn(t), isFalse);
  });

  testWidgets('never promises a server check that cannot run', (WidgetTester t) async {
    // The server's switch is on, but it gets no hard stops to check (driving detection off, only private circles).
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await t.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: CrashReportsScreen(
          loader: () async =>
              <String, dynamic>{'crashes': <dynamic>[], 'detection_enabled': true, 'server_checks': false}),
    ));
    await t.pumpAndSettle();
    expect(find.text(off), findsOneWidget);
    expect(switchOn(t), isFalse);
  });

  testWidgets('an older server, which only tells its switch, is not taken for a check without driving detection',
      (WidgetTester t) async {
    await pump(t, <String, Object>{}, server: null);
    expect(find.textContaining('the server still checks'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await pump(t, <String, Object>{DrivingSettings.sensorKey: false}, server: null);
    expect(find.text(off), findsOneWidget);
    expect(switchOn(t), isFalse);
  });

  testWidgets('an iPhone, which has no crash sensor, does not claim to watch', (WidgetTester t) async {
    PlatformFeatures.debugPlatform = TargetPlatform.iOS;
    addTearDown(() => PlatformFeatures.debugPlatform = null);
    await pump(t, <String, Object>{DrivingSettings.crashKey: true});
    expect(find.textContaining('This phone is not watching'), findsOneWidget);
  });

  testWidgets('an iPhone cannot turn on what nothing would run', (WidgetTester t) async {
    PlatformFeatures.debugPlatform = TargetPlatform.iOS;
    addTearDown(() => PlatformFeatures.debugPlatform = null);
    final List<bool> told = <bool>[];
    await pump(t, <String, Object>{}, server: false, tell: (bool v) async => told.add(v));
    expect(find.text(off), findsOneWidget);
    await tapSwitch(t);
    expect(told, isEmpty);
    expect(find.text(off), findsOneWidget);
    expect(switchOn(t), isFalse);
    expect(find.textContaining('needs the Android app'), findsOneWidget);
  });

  testWidgets('does not say off when the server could not be asked', (WidgetTester t) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await t.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: CrashReportsScreen(loader: () async => throw Exception('offline')),
    ));
    await t.pumpAndSettle();
    expect(find.text(off), findsNothing);
    expect(find.text('Could not check this setting'), findsOneWidget);
    expect(t.widget<DsToggleRow>(find.byType(DsToggleRow)).onChanged, isNull);
  });

  testWidgets('turning off while only the server checks tells the server', (WidgetTester t) async {
    final List<bool> told = <bool>[];
    await pump(t, <String, Object>{}, tell: (bool v) async => told.add(v));
    await tapSwitch(t);
    expect(told, <bool>[false]);
    expect(find.text(off), findsOneWidget);
    expect(switchOn(t), isFalse);
  });

  testWidgets('turning off without the server stops this phone and says the server still checks', (WidgetTester t) async {
    await pump(t, <String, Object>{DrivingSettings.crashKey: true}, tell: (_) async => throw Exception('offline'));
    await tapSwitch(t);
    expect(await DrivingSettings.crashEnabled(), isFalse);
    expect(find.text(off), findsNothing);
    expect(switchOn(t), isTrue);
    expect(find.textContaining('This phone is not watching, but the server still checks'), findsOneWidget);
    expect(find.textContaining('The server could not be told'), findsOneWidget);
  });
}
