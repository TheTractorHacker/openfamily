import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/screens/crash_countdown_screen.dart';
import 'package:openfamily/services/driving/crash_pending.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../redesign/harness.dart' show loadShotFonts;

void main() {
  late int now;

  Future<void> seed() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await CrashPendingStore.save(CrashPending.start(
      occurredAtMs: now,
      nowMs: now,
      peakG: 8,
      speedBeforeMps: 18,
      speedAfterMps: 0,
      lat: 1,
      lon: 2,
    ));
  }

  setUp(() => now = 5000000);

  testWidgets("shows the countdown and I'm OK cancels without sending",
      (WidgetTester tester) async {
    await seed();
    final List<CrashPending> sent = <CrashPending>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (BuildContext c) => TextButton(
          onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(
            builder: (_) => CrashCountdownScreen(
              now: () => now,
              haptics: false,
              send: (CrashPending p) async {
                sent.add(p);
                return const CrashSent('id');
              },
            ),
          )),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Are you OK?'), findsOneWidget);
    expect(find.text('30'), findsOneWidget);
    expect(find.text('I need help'), findsOneWidget);

    now += 10000;
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('20'), findsOneWidget);

    await tester.tap(find.byKey(const Key('crash-ok')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Are you OK?'), findsNothing);
    expect(sent, isEmpty);
    expect((await CrashPendingStore.load())!.cancelled, isTrue);
  });

  testWidgets('after the deadline it sends and offers a false-alarm button',
      (WidgetTester tester) async {
    await seed();
    final List<String> statuses = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: CrashCountdownScreen(
        now: () => now,
        haptics: false,
        send: (CrashPending p) async => const CrashSent('id-9'),
        markStatus: (String id, String status) async =>
            statuses.add('$id:$status'),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    now += 31000;
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Alert sent'), findsOneWidget);
    await tester.tap(find.byKey(const Key('crash-false-alarm')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(statuses, <String>['id-9:false_alarm']);
  });

  testWidgets('a failed send still says that nobody called emergency services', (WidgetTester tester) async {
    await seed();
    await tester.pumpWidget(MaterialApp(
      home: CrashCountdownScreen(now: () => now, haptics: false, send: (_) async => throw Exception('offline')),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    now += 31000;
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text("Couldn't reach the server. Retrying."), findsOneWidget);
    expect(find.text('Emergency services are not contacted.'), findsOneWidget);
    expect(find.byKey(const Key('crash-ok')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('on a short phone with larger text the warning is above the buttons', (WidgetTester tester) async {
    await seed();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await loadShotFonts();
    await tester.pumpWidget(MaterialApp(
      home: CrashCountdownScreen(now: () => now, haptics: false, send: (_) async => const CrashSent('id')),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.getRect(find.text('Emergency services are not contacted.')).bottom,
      lessThanOrEqualTo(tester.getRect(find.byKey(const Key('crash-ok'))).top),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opened on an alert already sent, closing works at once', (WidgetTester tester) async {
    await seed();
    await CrashPendingStore.markSent(const CrashSent('id-9'));
    final List<String> statuses = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: CrashCountdownScreen(
        now: () => now,
        haptics: false,
        send: (_) async => const CrashSent('id-9'),
        markStatus: (String id, String status) async => statuses.add(status),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('crash-close')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(statuses, <String>['ok']);
    await tester.pumpWidget(const SizedBox());
  });

  for (final Size size in const <Size>[Size(360, 640), Size(390, 844), Size(412, 915)]) {
    testWidgets('a late tap on "I need help" never marks the person okay at $size', (WidgetTester tester) async {
      await seed();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await loadShotFonts();
      final List<String> statuses = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: CrashCountdownScreen(
          now: () => now,
          haptics: false,
          send: (_) async => const CrashSent('id-9'),
          markStatus: (String id, String status) async => statuses.add(status),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      final Offset help = tester.getCenter(find.byKey(const Key('crash-help')));
      now += 31000;
      for (int i = 0; i < 20 && find.text('Alert sent').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Alert sent'), findsOneWidget);
      // Someone who keeps tapping for help, past the first two seconds.
      for (int i = 0; i < 6; i++) {
        await tester.tapAt(help);
        await tester.pump(const Duration(milliseconds: 600));
      }
      expect(statuses, isEmpty);
      expect(find.text('Alert sent'), findsOneWidget);
      // Once the taps stopped the button works.
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.tap(find.byKey(const Key('crash-close')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(statuses, <String>['ok']);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
