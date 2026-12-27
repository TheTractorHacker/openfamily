// The alert answers say how many people can be told ("recipients"). None means the screen must say so and offer
// a call or a text; no number (an older server) keeps the old behaviour.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/main.dart' show navigatorKey;
import 'package:openfamily/models/emergency_contact.dart';
import 'package:openfamily/screens/check_in_screen.dart';
import 'package:openfamily/screens/crash_countdown_screen.dart';
import 'package:openfamily/screens/help_alert_screen.dart';
import 'package:openfamily/screens/sos_screen.dart';
import 'package:openfamily/services/alert_reach.dart';
import 'package:openfamily/services/api_client.dart';
import 'package:openfamily/services/driving/crash_pending.dart';
import 'package:openfamily/services/location_reporter.dart';
import 'package:openfamily/services/offline/offline_queue.dart';
import 'package:openfamily/services/offline/queued_alert_outcome.dart';
import 'package:openfamily/services/watch/watch_bridge.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:openfamily/widgets/nobody_told.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/scripted_server.dart';

const String _reason = 'you are not in a circle, so nobody can be told';
const String _reasonShown = 'You are not in a circle, so nobody can be told.';
const (int, Object?) _noCircle = (409, <String, Object>{'error': _reason, 'code': 'no_circle'});

Map<String, Object> _alert(String type, [int? recipients]) =>
    <String, Object>{'id': 'a1', 'type': type, 'status': 'active', if (recipients != null) 'recipients': recipients};

const List<EmergencyContact> _contacts = <EmergencyContact>[
  EmergencyContact(id: '1', name: 'Mum', phone: '+49 170 1234567'),
];

void main() {
  late ScriptedServer server;

  setUp(() async {
    server = ScriptedServer();
    await server.install(prefs: <String, Object>{'sos_intro_seen': true});
    server.answers['GET /me/contacts'] =
        (200, <Object>[<String, Object>{'id': '1', 'name': 'Mum', 'phone': '+49 170 1234567'}]);
  });

  final Finder nobody = find.text(NobodyToldPage.title);
  final Finder call = find.byKey(const ValueKey<String>('nobody-call-contact'));
  final Finder text = find.byKey(const ValueKey<String>('nobody-text-contacts'));

  group('the answer', () {
    test('only a zero from the server means nobody', () {
      expect(nobodyTold(<String, Object>{'recipients': 0}), isTrue);
      expect(nobodyTold(<String, Object>{'recipients': 3}), isFalse);
      expect(nobodyTold(<String, Object>{'id': 'x'}), isFalse);
      expect(nobodyTold(null), isFalse);
    });

    test('only a 409 with the no_circle code is "no circle"', () {
      expect(isNoCircleError(const ApiException(409, 'x', code: 'no_circle')), isTrue);
      expect(isNoCircleError(const ApiException(409, 'x')), isFalse);
      expect(isNoCircleError(const ApiException(404, 'x', code: 'no_circle')), isFalse);
      expect(isNoCircleError(Exception('x')), isFalse);
    });

    test('the client keeps the server\'s code', () async {
      server.answers['POST /alerts/help'] = _noCircle;
      await expectLater(
        server.run(() => ApiClient.post('/alerts/help', body: <String, dynamic>{})),
        throwsA(isA<ApiException>()
            .having((ApiException e) => e.code, 'code', 'no_circle')
            .having((ApiException e) => e.message, 'message', _reason)),
      );
    });
  });

  group('SOS', () {
    Future<void> sos(WidgetTester t) async {
      await t.pumpWidget(const MaterialApp(home: SosScreen(smsConfigured: false)));
      await settleReal(t);
      await t.tap(find.byKey(const ValueKey<String>('sos-send-button')));
      await t.pump();
      await t.tap(find.text('Send SOS'));
      await settleReal(t);
    }

    Future<void> done(WidgetTester t) async {
      LocationReporter.stopSosBurst();
      await closeScreen(t);
    }

    testWidgets('that reaches nobody says so and offers a call and a text', (WidgetTester t) async {
      server.answers['POST /alerts/sos'] = (200, _alert('sos', 0));
      server.answers['GET /alerts/a1'] = (200, _alert('sos'));
      await server.run(() async {
        await sos(t);
        expect(find.text('SOS sent'), findsNothing);
        expect(nobody, findsOneWidget);
        expect(call, findsOneWidget);
        expect(text, findsOneWidget);
        expect(find.text('I\'m safe'), findsOneWidget);
        // Coming back must not turn it into "sent".
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(const MaterialApp(home: SosScreen(smsConfigured: false)));
        await settleReal(t);
        expect(find.text('SOS sent'), findsNothing);
        expect(nobody, findsOneWidget);
        await done(t);
      });
    });

    for (final int? n in <int?>[2, null]) {
      testWidgets('with recipients $n is shown as sent', (WidgetTester t) async {
        server.answers['POST /alerts/sos'] = (200, _alert('sos', n));
        await server.run(() async {
          await sos(t);
          expect(find.text('SOS sent'), findsOneWidget);
          expect(nobody, findsNothing);
          await done(t);
        });
      });
    }

    testWidgets('without a circle shows the server\'s reason and the same offers', (WidgetTester t) async {
      server.answers['POST /alerts/sos'] = _noCircle;
      await server.run(() async {
        await sos(t);
        expect(nobody, findsOneWidget);
        expect(find.text(_reasonShown), findsOneWidget);
        expect(call, findsOneWidget);
        expect(find.text('I\'m safe'), findsNothing, reason: 'the server kept no alert');
        await done(t);
      });
    });

    testWidgets('saved offline and then delivered to nobody says so', (WidgetTester t) async {
      server.down = true;
      await server.run(() async {
        await sos(t);
        expect(find.text('Your SOS was not sent'), findsOneWidget);
        await t.runAsync(() => OfflineQueue.instance.flush(send: (QueuedItem _) async => _alert('sos', 0)));
        await settleReal(t);
        expect(nobody, findsOneWidget);
        await done(t);
      });
    });

    testWidgets('saved offline and then refused for want of a circle shows the reason', (WidgetTester t) async {
      server.down = true;
      await server.run(() async {
        await sos(t);
        await t.runAsync(() => OfflineQueue.instance
            .flush(send: (QueuedItem _) async => throw const ApiException(409, _reason, code: 'no_circle')));
        await settleReal(t);
        expect(find.text(_reasonShown), findsOneWidget);
        await done(t);
      });
    });
  });

  group('saved offline, its screen closed, then', () {
    QueuedItem item(String path) => QueuedItem(
        id: 'w1',
        kind: path == '/alerts/sos' ? QueueKind.sos : QueueKind.checkin,
        method: 'POST',
        path: path,
        body: const <String, dynamic>{'lat': 1.0, 'lon': 2.0});

    Future<void> flush(WidgetTester t, String path, QueueSender send) async {
      final OfflineQueue q = OfflineQueue.instance;
      QueuedAlertOutcome.attach(q);
      QueuedAlertOutcome.attach(q); // twice must not open two pages
      await t.pumpWidget(MaterialApp(navigatorKey: navigatorKey, home: const Text('Map')));
      await t.runAsync(() async {
        await q.enqueue(item(path));
        await q.flush(send: send);
      });
      await settleReal(t);
    }

    for (final String path in <String>['/alerts/sos', '/alerts/help']) {
      testWidgets('$path to nobody opens the page over whatever is shown', (WidgetTester t) async {
        await server.run(() async {
          await flush(t, path, (QueuedItem _) async => _alert('x', 0));
          expect(nobody, findsOneWidget);
          expect(call, findsOneWidget);
          final SharedPreferences prefs = await SharedPreferences.getInstance();
          expect(prefs.getString('sos_active_alert_id'), path == '/alerts/sos' ? 'a1' : null);
          await t.tap(find.text('Done'));
          await settleReal(t);
          expect(find.text('Map'), findsOneWidget);
          await closeScreen(t);
        });
      });

      testWidgets('$path refused for want of a circle shows the reason', (WidgetTester t) async {
        await server.run(() async {
          await flush(t, path, (QueuedItem _) async => throw const ApiException(409, _reason, code: 'no_circle'));
          expect(find.text(_reasonShown), findsOneWidget);
          await closeScreen(t);
        });
      });
    }

    for (final int? n in <int?>[1, null]) {
      testWidgets('an SOS with recipients $n opens nothing', (WidgetTester t) async {
        await server.run(() async {
          await flush(t, '/alerts/sos', (QueuedItem _) async => _alert('sos', n));
          expect(nobody, findsNothing);
          expect(find.text('Map'), findsOneWidget);
          await closeScreen(t);
        });
      });
    }

    testWidgets('an open SOS screen shows it itself, once', (WidgetTester t) async {
      server.down = true;
      await server.run(() async {
        QueuedAlertOutcome.attach(OfflineQueue.instance);
        await t.pumpWidget(MaterialApp(navigatorKey: navigatorKey, home: const SosScreen(smsConfigured: false)));
        await settleReal(t);
        await t.tap(find.byKey(const ValueKey<String>('sos-send-button')));
        await t.pump();
        await t.tap(find.text('Send SOS'));
        await settleReal(t);
        await t.runAsync(() => OfflineQueue.instance.flush(send: (QueuedItem _) async => _alert('sos', 0)));
        await settleReal(t);
        expect(nobody, findsOneWidget);
        expect(find.text('I\'m safe'), findsOneWidget);
        expect(navigatorKey.currentState!.canPop(), isFalse);
        LocationReporter.stopSosBurst();
        await closeScreen(t);
      });
    });
  });

  group('help alert', () {
    Future<void> help(WidgetTester t) async {
      await t.pumpWidget(const MaterialApp(home: HelpAlertScreen()));
      await t.pump();
      await t.tap(find.widgetWithText(DsPillButton, 'Send help alert'));
      await settleReal(t);
    }

    testWidgets('that reaches nobody says so and offers contacts', (WidgetTester t) async {
      server.answers['POST /alerts/help'] = (200, _alert('help', 0));
      await server.run(() async {
        await help(t);
        expect(nobody, findsOneWidget);
        expect(call, findsOneWidget);
        expect(text, findsOneWidget);
        await closeScreen(t);
      });
    });

    testWidgets('without a circle shows the reason', (WidgetTester t) async {
      server.answers['POST /alerts/help'] = _noCircle;
      await server.run(() async {
        await help(t);
        expect(nobody, findsOneWidget);
        expect(find.text(_reasonShown), findsOneWidget);
        await closeScreen(t);
      });
    });

    testWidgets('from an older server is shown as sent', (WidgetTester t) async {
      server.answers['POST /alerts/help'] = (200, _alert('help'));
      await server.run(() async {
        await help(t);
        expect(nobody, findsNothing);
        expect(find.text('Help alert sent'), findsOneWidget);
        await closeScreen(t);
      });
    });

    testWidgets('refused for another reason is an ordinary failure', (WidgetTester t) async {
      server.answers['POST /alerts/help'] = (403, <String, Object>{'error': 'no'});
      await server.run(() async {
        await help(t);
        expect(nobody, findsNothing);
        expect(find.text('Help alert sent'), findsNothing);
        await closeScreen(t);
      });
    });
  });

  group('check-in', () {
    Future<void> checkIn(WidgetTester t, Future<Object?> Function(Map<String, dynamic>) send) async {
      await t.pumpWidget(MaterialApp(
        home: CheckInScreen(loadPlaces: () async => const [], loadPosition: () async => null, send: send),
      ));
      await t.pump();
      await t.enterText(find.byType(TextField), 'Library');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settleReal(t);
    }

    testWidgets('that reaches nobody says so and offers contacts', (WidgetTester t) async {
      await server.run(() async {
        await checkIn(t, (_) async => <String, Object>{'recipients': 0});
        expect(nobody, findsOneWidget);
        expect(find.text('Checked in'), findsNothing);
        expect(call, findsOneWidget);
        await closeScreen(t);
      });
    });

    testWidgets('without a circle shows the reason', (WidgetTester t) async {
      await server.run(() async {
        await checkIn(t, (_) async => throw const ApiException(409, _reason, code: 'no_circle'));
        expect(find.text(_reasonShown), findsOneWidget);
        await closeScreen(t);
      });
    });

    testWidgets('that reaches people is confirmed', (WidgetTester t) async {
      await server.run(() async {
        await checkIn(t, (_) async => <String, Object>{'recipients': 1});
        expect(nobody, findsNothing);
        expect(find.text('Checked in'), findsOneWidget);
        await closeScreen(t);
      });
    });
  });

  group('crash alert', () {
    const int now = 5000000;

    Future<void> crash(WidgetTester t, int? recipients) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await CrashPendingStore.save(CrashPending.start(
          occurredAtMs: now, nowMs: now, peakG: 8, speedBeforeMps: 18, speedAfterMps: 0, lat: 1, lon: 2));
      await t.pumpWidget(MaterialApp(
        home: CrashCountdownScreen(
          now: () => now + 31000,
          haptics: false,
          loadContacts: () async => _contacts,
          send: (CrashPending _) async => CrashSent('id-9', recipients: recipients),
        ),
      ));
      for (int i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
    }

    testWidgets('that reaches nobody says so and offers contacts', (WidgetTester t) async {
      await crash(t, 0);
      expect(find.text('Alert sent'), findsNothing);
      expect(nobody, findsOneWidget);
      expect(call, findsOneWidget);
      expect(text, findsOneWidget);
      await closeScreen(t);
    });

    for (final int? n in <int?>[1, null]) {
      testWidgets('with recipients $n is shown as sent', (WidgetTester t) async {
        await crash(t, n);
        expect(find.text('Alert sent'), findsOneWidget);
        expect(nobody, findsNothing);
        await closeScreen(t);
      });
    }
  });

  group('the offers', () {
    Future<List<Uri>> offers(WidgetTester t, List<EmergencyContact> contacts) async {
      final List<Uri> opened = <Uri>[];
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: EmergencyContactOffers(
            smsText: 'I need help.',
            loadContacts: () async => contacts,
            launcher: (Uri u) async {
              opened.add(u);
              return true;
            },
          ),
        ),
      ));
      await t.pumpAndSettle();
      return opened;
    }

    testWidgets('call and text the saved contact', (WidgetTester t) async {
      final List<Uri> opened = await offers(t, _contacts);
      await t.tap(find.text('Call Mum'));
      await t.pumpAndSettle();
      await t.tap(text);
      await t.pumpAndSettle();
      expect(opened.first.scheme, 'tel');
      expect(opened.first.path, '+491701234567');
      expect(opened.last.toString(), allOf(contains('+491701234567'), contains('I%20need%20help')));
    });

    testWidgets('say so when no contact is saved', (WidgetTester t) async {
      await offers(t, const <EmergencyContact>[]);
      expect(call, findsNothing);
      expect(find.textContaining('You have no emergency contacts saved'), findsOneWidget);
    });
  });

  group('from the watch', () {
    test('an SOS that reaches nobody is not reported as done', () async {
      server.answers['POST /alerts/sos'] = (200, _alert('sos', 0));
      await expectLater(server.run(() => const ApiWatchActions().sos()), throwsA(isA<NobodyToldException>()));
      LocationReporter.stopSosBurst();
    });

    test('a check-in that reaches people is', () async {
      server.answers['POST /alerts/check-in'] = (200, _alert('checkin', 1));
      await server.run(() => const ApiWatchActions().checkIn());
    });
  });
}
