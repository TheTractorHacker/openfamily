import 'dart:ui' show SemanticsFlag;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:openfamily/models/alert.dart';
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/place.dart';
import 'package:openfamily/screens/alert_received_screen.dart';
import 'package:openfamily/screens/alerts_history_screen.dart';
import 'package:openfamily/screens/change_password_screen.dart';
import 'package:openfamily/screens/check_in_screen.dart';
import 'package:openfamily/screens/circles_screen.dart';
import 'package:openfamily/screens/delete_account_screen.dart';
import 'package:openfamily/screens/login_screen.dart';
import 'package:openfamily/screens/place_picker_screen.dart';
import 'package:openfamily/screens/reset_password_screen.dart';
import 'package:openfamily/screens/sign_up_screen.dart';
import 'package:openfamily/screens/sos_screen.dart';
import 'package:openfamily/services/alert_service.dart';
import 'package:openfamily/services/offline/offline_cache.dart';
import 'package:openfamily/services/offline/offline_queue.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/driving_page_widgets.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:openfamily/widgets/safety_kit.dart' show ErrorNotice;
import 'package:openfamily/widgets/settings_parts.dart';
import 'package:openfamily/widgets/trusted_server_prompt.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../redesign/harness.dart' show loadShotFonts;
import 'alert_screens_test.dart' show FakeAlertService, FakeDialer;
import 'circles_screens_test.dart' show FakeCircleService;

/// Small phones, open keyboards, landscape and large text: what the person needs stays in view.
/// Real fonts, so the measures are those of a phone.
Future<void> _show(WidgetTester t, Widget page, {required Size size, double keyboard = 0, double text = 1}) async {
  await loadShotFonts();
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.view.viewInsets = FakeViewPadding(bottom: keyboard);
  t.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await t.pumpWidget(MaterialApp(theme: buildDarkTheme(), home: page));
  await t.pump(const Duration(milliseconds: 100));
  await t.pump(const Duration(milliseconds: 100));
}

/// Scrolls the page until [f] is in view (lists build lazily).
Future<void> _reach(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) await t.scrollUntilVisible(f, 100, scrollable: find.byType(Scrollable).first);
  await t.ensureVisible(f);
  await t.pump();
}

/// Really on the screen: a touch on its middle reaches it.
void _expectSeen(WidgetTester t, Finder f) => expect(f.hitTestable(), findsOneWidget);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('circles', () {
    for (final (Size size, double text) in const <(Size, double)>[(Size(360, 640), 2), (Size(640, 360), 1)]) {
      for (final String state in const <String>['empty', 'failed', 'listed']) {
        testWidgets('$state at $size x$text still offers a new circle and joining', (WidgetTester t) async {
          final FakeCircleService s = FakeCircleService();
          if (state == 'empty') s.circles = <Circle>[];
          if (state == 'failed') s.listError = Exception('x');
          await _show(t, CirclesScreen(service: s), size: size, text: text);
          for (final String label in const <String>['New circle', 'Join with a code']) {
            await _reach(t, find.text(label));
            _expectSeen(t, find.text(label));
          }
          expect(t.takeException(), isNull);
        });
      }
    }
  });

  group('a failure shows where the button is', () {
    for (final Size size in const <Size>[Size(360, 640), Size(375, 667), Size(360, 740), Size(390, 844), Size(640, 360)]) {
      testWidgets('acknowledge at $size', (WidgetTester t) async {
        await _show(
          t,
          AlertReceivedScreen(
            alert: AlertSummary(
              id: 'a',
              userId: 'u',
              senderName: 'Jordan',
              kind: AlertKind.sos,
              status: 'active',
              note: 'Please come and get me',
              createdAt: DateTime.now(),
            ),
            service: FakeAlertService(failAck: true),
            dialer: FakeDialer(),
          ),
          size: size,
        );
        await _reach(t, find.text('Acknowledge'));
        await t.tap(find.text('Acknowledge'));
        await t.pumpAndSettle();
        _expectSeen(t, find.textContaining('server had a problem', findRichText: true));
        expect(t.takeException(), isNull);
      });
    }

    for (final (Size size, double text) in const <(Size, double)>[(Size(360, 640), 1), (Size(360, 780), 1), (Size(360, 640), 1.6)]) {
      testWidgets('check in from the end of a long list at $size x$text', (WidgetTester t) async {
        await _show(
          t,
          CheckInScreen(
            loadPosition: () async => null,
            loadPlaces: () async => <Place>[
              for (int i = 0; i < 9; i++)
                Place(
                  id: '$i',
                  name: 'Place $i',
                  icon: Place.iconForType('custom'),
                  address: '',
                  position: LatLng(i / 100, 0),
                  radiusMeters: 100,
                  type: 'custom',
                ),
            ],
            send: (_) async => throw Exception('x'),
          ),
          size: size,
          text: text,
        );
        await _reach(t, find.text('Place 8'));
        await t.tap(find.text('Place 8'));
        await t.pumpAndSettle();
        _expectSeen(t, find.textContaining('Not sent', findRichText: true));
      });
    }

    testWidgets('load older alerts', (WidgetTester t) async {
      final _FirstPageOnly service = _FirstPageOnly();
      await _show(t, AlertsHistoryScreen(service: service, selfUserId: 'me'), size: const Size(390, 844));
      await t.tap(find.text('Load older alerts'));
      await t.pumpAndSettle();
      _expectSeen(t, find.byType(ErrorNotice));
      _expectSeen(t, find.text('Load older alerts'));
    });

    testWidgets('reset password with the keyboard open', (WidgetTester t) async {
      await _show(t, const ResetPasswordScreen(), size: const Size(360, 640), keyboard: 290);
      await _reach(t, find.widgetWithText(DsPillButton, 'Reset password'));
      await t.tap(find.widgetWithText(DsPillButton, 'Reset password'));
      await t.pumpAndSettle();
      _expectSeen(t, find.text('Enter your email and the reset code.'));
    });

    for (final (Size size, double keyboard) in const <(Size, double)>[
      (Size(360, 640), 0),
      (Size(360, 640), 290),
      (Size(390, 844), 0),
      (Size(390, 844), 336),
    ]) {
      testWidgets('change password at $size, keyboard $keyboard', (WidgetTester t) async {
        await _show(t, const ChangePasswordScreen(totpEnabled: true), size: size, keyboard: keyboard);
        final Finder button = find.widgetWithText(DsPillButton, 'Change password');
        await _reach(t, button);
        await t.tap(button);
        await t.pumpAndSettle();
        _expectSeen(t, find.text('Enter your current password.'));
      });

      testWidgets('delete account at $size, keyboard $keyboard', (WidgetTester t) async {
        await _show(t, const DeleteAccountScreen(totpEnabled: true), size: size, keyboard: keyboard);
        final Finder box = find.textContaining('I understand', findRichText: true);
        await _reach(t, box);
        await t.tap(box);
        await t.pump();
        final Finder button = find.widgetWithText(DsPillButton, 'Delete my account');
        await _reach(t, button);
        await t.tap(button);
        await t.pumpAndSettle();
        _expectSeen(t, find.text('Enter your password.'));
      });
    }

    testWidgets('a second, different error is brought into view too', (WidgetTester t) async {
      await _show(t, const ResetPasswordScreen(), size: const Size(360, 640), keyboard: 290);
      Finder input(String label) => find.descendant(
            of: find.widgetWithText(DsTextField, label, skipOffstage: false),
            matching: find.byType(EditableText, skipOffstage: false),
            skipOffstage: false,
          );
      await _reach(t, find.widgetWithText(DsPillButton, 'Reset password'));
      await t.tap(find.widgetWithText(DsPillButton, 'Reset password'));
      await t.pumpAndSettle();
      for (final (String label, String text) in const <(String, String)>[
        ('Email', 'a@b.c'),
        ('Reset code', 'ABCD'),
        ('Confirm new password', 'x'),
      ]) {
        await _reach(t, input(label));
        await t.enterText(input(label), text);
        await t.pumpAndSettle();
      }
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(t.widget<DsMessage>(find.byType(DsMessage)).text, contains('at least 8'));
      _expectSeen(t, find.byType(DsMessage));
    });

    testWidgets('reset password with room for the pinned button', (WidgetTester t) async {
      await _show(t, const ResetPasswordScreen(), size: const Size(390, 844), keyboard: 336);
      await t.tap(find.widgetWithText(DsPillButton, 'Reset password'));
      await t.pumpAndSettle();
      _expectSeen(t, find.text('Enter your email and the reset code.'));
    });
  });

  group('typing', () {
    for (final (Size size, double keyboard) in const <(Size, double)>[
      (Size(320, 568), 253),
      (Size(360, 640), 290),
      (Size(375, 667), 304),
    ]) {
      testWidgets('sign in and sign up keep a whole field in view at $size', (WidgetTester t) async {
        final Finder password = find.widgetWithText(DsTextField, 'Password');
        for (final Widget page in const <Widget>[LoginScreen(), SignUpScreen()]) {
          await _show(t, page, size: size, keyboard: keyboard);
          expect(t.takeException(), isNull);
          // A label and its field are 74 dp.
          expect(t.getSize(find.byType(ListView)).height, greaterThan(150));
          await _reach(t, password);
          await t.tap(password);
          await t.pump(const Duration(milliseconds: 300));
          final Rect list = t.getRect(find.byType(ListView));
          final Rect field = t.getRect(password);
          expect(field.top, greaterThanOrEqualTo(list.top));
          expect(field.bottom, lessThanOrEqualTo(list.bottom));
        }
      });
    }

    testWidgets('opening the keyboard after an error does not scroll away from the field', (WidgetTester t) async {
      await _show(t, const ResetPasswordScreen(), size: const Size(360, 640));
      await t.tap(find.widgetWithText(DsPillButton, 'Reset password'));
      await t.pumpAndSettle();
      await t.showKeyboard(find.byType(EditableText).first);
      t.view.viewInsets = const FakeViewPadding(bottom: 290);
      await t.pumpAndSettle();
      _expectSeen(t, find.byType(EditableText).first);
    });

    double form(WidgetTester t) => t.getSize(find.byType(SingleChildScrollView).first).height;
    for (final (Size size, double keyboard, double least) in const <(Size, double, double)>[
      (Size(320, 568), 253, 150),
      (Size(360, 640), 270, 140),
      (Size(640, 360), 200, 74),
    ]) {
      testWidgets('the place picker leaves room for the form at $size', (WidgetTester t) async {
        await _show(t, const PlacePickerScreen(placeName: '', icon: Icons.place), size: size, keyboard: keyboard);
        expect(t.takeException(), isNull);
        expect(form(t), greaterThanOrEqualTo(least));
        expect(find.byType(FlutterMap), findsOneWidget, reason: 'a picked suggestion moves it');
        await t.ensureVisible(find.text('Save place'));
        await t.pump();
        _expectSeen(t, find.text('Save place'));
      });
    }
  });

  group('SOS that was not sent', () {
    for (final bool contacts in const <bool>[false, true]) {
      for (final (Size size, double text) in const <(Size, double)>[
        (Size(640, 360), 1),
        (Size(780, 360), 1),
        (Size(844, 390), 1),
        (Size(320, 568), 2),
        (Size(360, 640), 1),
        (Size(390, 844), 1),
      ]) {
        testWidgets('says so at $size x$text, contacts: $contacts', (WidgetTester t) async {
          await t.runAsync(() async {
            if (contacts) {
              await OfflineCache.instance.write('emergency-contacts', <Object>[
                <String, dynamic>{'id': '1', 'name': 'Grandma', 'phone': '5555550142'},
              ]);
            }
            await OfflineQueue.instance
                .enqueue(QueuedItem(id: 'q1', kind: QueueKind.sos, method: 'POST', path: '/alerts/sos'));
          });
          await _show(t, SosScreen(smsConfigured: true, dialer: FakeDialer()), size: size, text: text);
          for (int i = 0; i < 6; i++) {
            await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
            await t.pump(const Duration(milliseconds: 100));
          }
          expect(t.takeException(), isNull);
          expect(find.byKey(const ValueKey<String>('sos-sms-fallback')), contacts ? findsOneWidget : findsNothing);
          final Finder title = find.text('Your SOS was not sent');
          _expectSeen(t, title);
          expect(t.getRect(title).bottom, lessThanOrEqualTo(size.height));
          for (final String key in const <String>['sos-retry-now', 'sos-cancel-queued']) {
            await t.ensureVisible(find.byKey(ValueKey<String>(key)));
            await t.pump();
            _expectSeen(t, find.byKey(ValueKey<String>(key)));
          }
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 2));
        });
      }
    }
  });

  group('small controls', () {
    /// How far around [f]'s centre a touch still counts.
    Future<int> hits(WidgetTester t, Finder f, int Function() count) async {
      final Offset c = t.getCenter(f);
      final int before = count();
      for (final Offset d in const <Offset>[Offset(-21, 0), Offset(21, 0), Offset(0, -21), Offset(0, 21)]) {
        await t.tapAt(c + d);
        await t.pump();
      }
      return count() - before;
    }

    testWidgets('the cross of a notice takes touches over its whole 44 dp', (WidgetTester t) async {
      int n = 0;
      await _show(
        t,
        Scaffold(body: ListView(children: <Widget>[TrustedServerPrompt(onOpen: () {}, onDismiss: () => n++)])),
        size: const Size(390, 844),
      );
      expect(await hits(t, find.byTooltip('Dismiss'), () => n), 4);
      await _show(
        t,
        Scaffold(body: ListView(children: <Widget>[DsNotice(title: 'Title', message: 'Words', onDismiss: () => n++)])),
        size: const Size(390, 844),
      );
      expect(await hits(t, find.byTooltip('Dismiss'), () => n), 4);
    });

    testWidgets('a switch row is one stop that says its state and can be tapped', (WidgetTester t) async {
      final SemanticsHandle h = t.ensureSemantics();
      await _show(
        t,
        Scaffold(body: DsToggleRow(title: 'Alerts', subtitle: 'sub', value: true, onChanged: (_) {})),
        size: const Size(390, 844),
      );
      expect(
        t.getSemantics(find.text('Alerts')),
        isSemantics(label: 'Alerts\nsub', isToggled: true, isEnabled: true, hasTapAction: true),
      );
      expect(find.semantics.byFlag(SemanticsFlag.hasToggledState), findsOne);
      h.dispose();
    });

    testWidgets('a screen reader reaches both the switch and its explanation', (WidgetTester t) async {
      final SemanticsHandle h = t.ensureSemantics();
      bool? set;
      await _show(
        t,
        Scaffold(body: DsToggleRow(title: 'Alerts', info: 'Why', value: true, onChanged: (bool v) => set = v)),
        size: const Size(390, 844),
      );
      t.semantics.tap(find.semantics.byFlag(SemanticsFlag.hasToggledState));
      await t.pumpAndSettle();
      expect(set, isFalse);
      expect(find.text('Why'), findsNothing);
      t.semantics.tap(find.semantics.byLabel('More about Alerts'));
      await t.pumpAndSettle();
      expect(find.text('Why'), findsOneWidget);
      h.dispose();
    });

    testWidgets('a row that folds open says so on the node that is tapped', (WidgetTester t) async {
      final SemanticsHandle h = t.ensureSemantics();
      await _show(
        t,
        const Scaffold(body: SettingsExpandRow(title: 'Older sessions', children: <Widget>[Text('inside')])),
        size: const Size(390, 844),
      );
      Matcher row({required bool open}) =>
          isSemantics(label: 'Older sessions', hasExpandedState: true, isExpanded: open, hasTapAction: true);
      expect(t.getSemantics(find.text('Older sessions')), row(open: false));
      await t.tap(find.text('Older sessions'));
      await t.pump();
      expect(t.getSemantics(find.text('Older sessions')), row(open: true));
      h.dispose();
    });

    for (final double width in const <double>[344, 360, 375, 390, 412]) {
      testWidgets('the Driving title stays on one line at $width', (WidgetTester t) async {
        Widget button() => DsIconButton(icon: OrbIcons.mail, tooltip: 'x', onPressed: () {});
        await _show(
          t,
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topCenter,
                child: DrivingHeader(period: 'week', onPeriod: (_) {}, trailing: <Widget>[button(), button()]),
              ),
            ),
          ),
          size: Size(width, 700),
        );
        expect(t.takeException(), isNull);
        final Rect title = t.getRect(find.text('Driving'));
        expect(title.height, lessThan(40));
        expect(title.width, greaterThan(95), reason: 'full size, not shrunk');
        if (width >= 390) expect(t.getCenter(find.text('Week')).dy, closeTo(title.center.dy, 8));
      });
    }
  });
}

class _FirstPageOnly extends AlertService {
  @override
  Future<AlertPage> list({int limit = 20, String? before}) async {
    if (before != null) throw Exception('x');
    return AlertPage(
      <AlertSummary>[
        for (int i = 0; i < 20; i++)
          AlertSummary(
            id: '$i',
            userId: 'u',
            senderName: 'Jordan',
            kind: AlertKind.help,
            status: 'resolved',
            note: '',
            createdAt: DateTime.now().subtract(Duration(hours: i)),
          ),
      ],
      'x',
    );
  }
}
