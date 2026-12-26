import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/screens/diagnostics_screen.dart';
import 'package:openfamily/services/diagnostics/diag_model.dart';

void main() {
  testWidgets('shows plain-language problems with a fix button, and copies a redacted report', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (MethodCall call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
      return null;
    });
    final DateTime now = DateTime.utc(2026, 3, 10, 12);
    await tester.pumpWidget(MaterialApp(
      home: DiagnosticsScreen(
        collect: () async => DiagFacts(
          now: now,
          manufacturer: 'Samsung',
          model: 'S23',
          osRelease: '14',
          locationService: true,
          locationPermission: 'while_in_use',
          preciseLocation: true,
          notificationsGranted: true,
          ignoringBatteryOptimizations: false,
          backgroundRestricted: false,
          networkOnline: true,
          server: ServerState.ok,
          serverHost: 'family.example.com',
          lastReportAt: now.subtract(const Duration(hours: 9)),
          outboxPending: 0,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Your phone is probably not reporting'), findsOneWidget);
    expect(find.text('Location permission'), findsOneWidget);
    expect(find.textContaining('Allow all the time'), findsWidgets);
    expect(find.text('Open app permissions'), findsOneWidget);
    expect(find.text('Open battery settings'), findsOneWidget);

    // What works is a line with a short answer; the whole sentence is one tap away.
    expect(find.text('Your Orbitly server'), findsOneWidget);
    expect(find.text('Signed in · family.example.com'), findsOneWidget);

    await tester.tap(find.text('Copy report'));
    await tester.pump();
    expect(copied, isNotNull);
    expect(copied, contains('[FAIL] Location permission'));
    expect(copied, contains('[WARN] Battery and background limits'));
    expect(copied!.split('\nThis report contains').first.toLowerCase(), isNot(contains('token')));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('every check is on the page, whatever its status', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final DateTime now = DateTime.utc(2026, 3, 10, 12);
    // Hardly anything known: several checks answer "info" instead of pass or fail.
    final DiagFacts facts = DiagFacts(
      now: now,
      manufacturer: 'Samsung',
      locationService: true,
      locationPermission: 'always',
      networkOnline: true,
      hasPrivateCircle: true,
    );
    final List<DiagCheck> checks = evaluateDiagnostics(facts);
    expect(checks.where((DiagCheck c) => c.status == DiagStatus.info), isNotEmpty);
    await tester.pumpWidget(MaterialApp(home: DiagnosticsScreen(collect: () async => facts)));
    await tester.pumpAndSettle();
    expect(find.text('Good to know'), findsOneWidget);
    const Map<String, String> short = <String, String>{
      'last_upload': 'Last upload received',
      'background_service': 'Background tracking',
    };
    for (final DiagCheck c in checks) {
      final String title = c.status == DiagStatus.pass ? (short[c.id] ?? c.title) : c.title;
      expect(find.text(title), findsOneWidget, reason: c.id);
    }
    final DiagCheck ok = checks.firstWhere((DiagCheck c) => c.status == DiagStatus.pass);
    await tester.tap(find.text(short[ok.id] ?? ok.title));
    await tester.pumpAndSettle();
    expect(find.text(ok.detail), findsOneWidget, reason: 'the full sentence opens');
  });
}
