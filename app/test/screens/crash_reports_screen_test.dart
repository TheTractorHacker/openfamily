import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/screens/crash_reports_screen.dart';
import 'package:openfamily/services/driving/driving_settings.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> pump(WidgetTester t, Map<String, Object> prefs, {bool server = true}) async {
    SharedPreferences.setMockInitialValues(prefs);
    await t.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: CrashReportsScreen(
        loader: () async => <String, dynamic>{'crashes': <dynamic>[], 'detection_enabled': server},
      ),
    ));
    await t.pumpAndSettle();
  }

  const String off = 'Off: crashes are not detected or shared';

  testWidgets('says off while this phone does not look for crashes', (WidgetTester t) async {
    await pump(t, <String, Object>{});
    expect(find.text(off), findsOneWidget);
  });

  testWidgets('says on when the server and this phone are both on', (WidgetTester t) async {
    await pump(t, <String, Object>{DrivingSettings.crashKey: true});
    expect(find.text(off), findsNothing);
    expect(find.textContaining('Your circle is told'), findsOneWidget);
  });

  testWidgets('says off when the server does not share crashes', (WidgetTester t) async {
    await pump(t, <String, Object>{DrivingSettings.crashKey: true}, server: false);
    expect(find.text(off), findsOneWidget);
  });
}
