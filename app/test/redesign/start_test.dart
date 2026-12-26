import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/place.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:openfamily/models/security_models.dart';
import 'package:openfamily/screens/add_locations_screen.dart';
import 'package:openfamily/screens/circle_create_screen.dart';
import 'package:openfamily/screens/create_circle_screen.dart';
import 'package:openfamily/screens/create_or_join_circle_screen.dart';
import 'package:openfamily/screens/join_circle_screen.dart';
import 'package:openfamily/screens/keep_alive_screen.dart';
import 'package:openfamily/screens/legacy_upgrade_screen.dart';
import 'package:openfamily/screens/login_screen.dart';
import 'package:openfamily/screens/onboarding_screen.dart';
import 'package:openfamily/screens/permissions_screen.dart';
import 'package:openfamily/screens/place_picker_screen.dart';
import 'package:openfamily/screens/recovery_screens.dart';
import 'package:openfamily/screens/reset_password_screen.dart';
import 'package:openfamily/screens/server_config_screen.dart';
import 'package:openfamily/screens/sign_up_screen.dart';
import 'package:openfamily/screens/trusted_server_screen.dart';
import 'package:openfamily/screens/two_factor_screen.dart';
import 'package:openfamily/screens/welcome_screen.dart';
import 'package:openfamily/services/diagnostics/diag_model.dart';
import 'package:openfamily/services/diagnostics/tracking_health.dart';
import 'package:openfamily/services/e2ee/e2ee_models.dart';
import 'package:openfamily/services/e2ee/e2ee_service.dart';
import 'package:openfamily/services/e2ee/e2ee_trust.dart';
import 'package:openfamily/services/e2ee/e2ee_vault.dart';
import 'package:openfamily/services/e2ee/new_circle_setup.dart';
import 'package:openfamily/services/join_service.dart';
import 'package:openfamily/services/security_api.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/add_server_sheet.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:openfamily/widgets/trusted_server_prompt.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_e2ee_server.dart';
import '../support/fake_processing_controller.dart';
import '../support/viewer_fixture.dart';
import 'harness.dart' as harness;

/// Pictures of the first-run, sign-in and server screens for a side by side with the mockups.
/// Skipped without an output directory (see harness.dart).
///
/// Every page is also laid out, always, on a 360 x 740 phone with system bars at normal and at 1.3x text, and at 1.3x
/// in a window tall enough to build all of it: an overflow fails the test.

({String name, double height, double scale, EdgeInsets bars})? _fit;

const List<({String name, double height, double scale, EdgeInsets bars})> _fits = <({String name, double height, double scale, EdgeInsets bars})>[
  (name: '360 x 740', height: 740, scale: 1, bars: EdgeInsets.only(top: 40, bottom: 34)),
  (name: '360 x 740 at 1.3x', height: 740, scale: 1.3, bars: EdgeInsets.only(top: 40, bottom: 34)),
  (name: '360 wide in full at 1.3x', height: 3000, scale: 1.3, bars: EdgeInsets.zero),
];

Future<void> shoot(
  WidgetTester tester,
  String name,
  Widget screen, {
  double height = 844,
  bool dark = true,
  double textScale = 1,
  bool pushed = true,
  void Function(BuildContext context)? open,
  Future<void> Function(WidgetTester tester)? before,
}) async {
  final ({String name, double height, double scale, EdgeInsets bars})? f = _fit;
  await harness.shoot(
    tester,
    f == null ? name : 'fit/$name ${f.name}',
    screen,
    width: f == null ? 390 : 360,
    height: f?.height ?? height,
    textScale: f?.scale ?? textScale,
    padding: f?.bars ?? EdgeInsets.zero,
    dark: dark,
    pushed: pushed,
    open: open,
    before: before,
  );
}

void shotTest(String name, Future<void> Function(WidgetTester tester) body) {
  harness.shotTest(name, body);
  for (final ({String name, double height, double scale, EdgeInsets bars}) f in _fits) {
    testWidgets('fits ${f.name}: $name', (WidgetTester t) async {
      _fit = f;
      addTearDown(() => _fit = null);
      await body(t);
    });
  }
}

/// On a small screen, scrolls to what is tapped or typed in.
Future<void> _reach(WidgetTester t, Finder f) async {
  if (_fit == null) return;
  if (f.evaluate().isEmpty) await t.scrollUntilVisible(f, 120, scrollable: find.byType(Scrollable).first);
  await t.ensureVisible(f.last);
  await t.pump();
}

const Circle _family = Circle(
  id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
  name: 'Family',
  role: 'admin',
  sharingEnabled: true,
  memberCount: 3,
  e2eeMode: 'private',
);

/// The page the sheet mockups dim.
class _CirclePage extends StatelessWidget {
  const _CirclePage();
  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsScreen(
      root: true,
      title: 'Circle',
      children: <Widget>[
        DsCard(
          radius: 20,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text('Family', style: AppType.heading.copyWith(height: AppType.normalLine, color: c.text)),
            Text('Private circle', style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted)),
          ]),
        ),
      ],
    );
  }
}

class _SecurityApi implements SecurityApi {
  @override
  Future<TotpSetup> totpSetup(String password) async => const TotpSetup(secret: 'JBSWY3DPEHPK3PXP', otpauthUri: 'otpauth://totp/x');
  @override
  Future<List<String>> totpEnable(String code) async => const <String>[
        'A7K2M-QX4PD', 'H9TRW-3NCVB', 'K4LDM-8ZQYE', 'P2XFG-6JHSA', 'R8BNC-5TWUK', //
        'D3MVE-9PLQX', 'W6QHA-2KRDN', 'T5YJS-7FGMC', 'N9CPL-4BXZE', 'E2UGV-8HAWT',
      ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoScreenSecurity extends ScreenSecurity {
  const _NoScreenSecurity();
  @override
  Future<void> setSecure(bool on) async {}
}

/// Hands out the words of the mockup instead of random ones.
class _PhraseService implements E2eeService {
  @override
  RecoverySetup newRecoverySetup() => RecoverySetup(
      Uint8List(32),
      'amber basket cedar dolphin ember falcon garden harbor island jacket kettle lantern '
      'meadow nickel orchard pebble quartz river saddle timber umbrella velvet walnut zipper');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Three settings to look at and the rest right, on a phone without extra battery screens.
DiagFacts _threeToFix() => DiagFacts(
      now: DateTime.utc(2026, 12, 1, 12),
      manufacturer: 'Google',
      locationService: true,
      locationPermission: 'while_in_use',
      notificationsGranted: false,
      ignoringBatteryOptimizations: false,
      backgroundRestricted: false,
      backgroundServiceRunning: true,
      tracking: const TrackingHealthFacts(),
    );

const String _uA = '11111111-1111-4111-8111-111111111111';
const String _uB = '22222222-2222-4222-8222-222222222222';
const String _uC = '33333333-3333-4333-8333-333333333333';

Future<void> _type(WidgetTester t, String label, String text) async {
  await _reach(t, find.widgetWithText(DsTextField, label));
  await t.enterText(find.descendant(of: find.widgetWithText(DsTextField, label), matching: find.byType(TextField)), text);
}

Future<void> _wait(WidgetTester t) async {
  for (int i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _blur(WidgetTester t) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _tap(WidgetTester t, String key) async {
  await _reach(t, find.byKey(Key(key)));
  await t.tap(find.byKey(Key(key)));
  await t.pump(const Duration(milliseconds: 100));
}

Future<void> _text(WidgetTester t, String text) async {
  await _reach(t, find.text(text));
  await t.tap(find.text(text).last);
  for (int i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  shotTest('Welcome', (WidgetTester t) => shoot(t, 'Welcome', const WelcomeScreen(), pushed: false));

  for (final (String name, int page) in <(String, int)>[('Onboarding1', 0), ('Onboarding', 1), ('Onboarding3', 2), ('Onboarding2', 3), ('Onboarding5', 4)]) {
    shotTest(
      name,
      (WidgetTester t) => shoot(
        t,
        name,
        OnboardingScreen(userId: 'u1', openBatterySettings: () async {}),
        pushed: false,
        before: (WidgetTester t) async {
          for (int i = 0; i < page; i++) {
            await _text(t, 'Next');
          }
        },
      ),
    );
  }

  shotTest('ServerConfig', (WidgetTester t) async {
    await ServerConfig.instance.setUrl('https://home.example.com');
    await shoot(t, 'ServerConfig', const ServerConfigScreen(), pushed: false);
  });

  Future<void> addServer(WidgetTester t, String name, List<String> keys) {
    final FakeProcessingController c = FakeProcessingController(FakeProcessingController.snapshot(serverKey: false, assist: false))
      ..profile = const ServerProfile(known: true, profile: 'home', effective: 'home', recommendedLane: 'server', enabled: true)
      ..join = const ServerJoinInfo(builtin: true, waiting: true, canApprove: true, short: '4F2A 91C7 D03E 6B58', digits: '11111 22222 33333 44444 55555 66666 77777 88888 99999 00000 11111 22222');
    return shoot(
      t,
      name,
      const _CirclePage(),
      pushed: false,
      before: (WidgetTester t) async {
        showAddServerSheet(t.element(find.byType(_CirclePage)), circle: _family, controller: c);
        for (int i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        for (final String k in keys) {
          await _tap(t, k);
        }
      },
    );
  }

  shotTest('AddServer', (WidgetTester t) => addServer(t, 'AddServer', <String>[]));
  shotTest('AddServer2', (WidgetTester t) => addServer(t, 'AddServer2', <String>['add-server-next']));
  shotTest('AddServer3', (WidgetTester t) => addServer(t, 'AddServer3', <String>['add-server-next', 'add-server-same']));
  shotTest('AddServerStop', (WidgetTester t) => addServer(t, 'AddServerStop', <String>['add-server-next', 'add-server-different']));

  Future<E2eeService> trusted(WidgetTester t, {required bool enabled}) async {
    final FakeE2eeServer server = FakeE2eeServer()..names.addAll(<String, String>{_uA: 'Alex', _uB: 'Sam', _uC: 'Jordan'});
    server.circle(_family.id, members: <String>[_uA, _uB, _uC], admin: _uA);
    E2eeService mk(String u) => E2eeService(api: server.client(u), vault: MemoryVault(), trust: TrustStore(MemoryTrustKv()), userIdProvider: () async => u);
    final E2eeService alex = mk(_uA), sam = mk(_uB), jordan = mk(_uC);
    await t.runAsync(() async {
      await alex.registerThisDevice();
      await sam.registerThisDevice();
      await jordan.registerThisDevice();
      await alex.enableCircle(_family.id);
      if (!enabled) return;
      final ViewerFixture v = await ViewerFixture.create(_uA);
      final String ap = await alex.approveLinkRequest(await alex.inspectViewerRequest(await v.request(kind: 'server', name: 'Orbitly server')));
      await v.register(server, ap, kind: 'server', label: 'Orbitly server');
      server
        ..pinnedServerDevice = v.deviceId
        ..serverModeEnabled = true;
      await sam.consentToServer(_family.id);
    });
    server.serverModeEnabled = enabled;
    return alex;
  }

  for (final (String name, bool enabled, double height) in <(String, bool, double)>[('TrustedServer', true, 1507), ('TrustedServer2', false, 1213)]) {
    shotTest(name, (WidgetTester t) async {
      final E2eeService svc = await trusted(t, enabled: enabled);
      await shoot(t, name, TrustedServerScreen(circle: _family, service: svc), height: height, before: _wait);
    });
  }

  shotTest('TrustedPrompt', (WidgetTester t) => shoot(
        t,
        'TrustedPrompt',
        DsScreen(title: 'Family', backSize: 46, children: <Widget>[
          const DsCard(child: SizedBox(height: 34)),
          TrustedServerPrompt(onOpen: () {}, onDismiss: () {}),
        ]),
      ));
  shotTest('TrustedPrompt2', (WidgetTester t) => shoot(
        t,
        'TrustedPrompt2',
        const DsScreen(title: 'Family', backSize: 46),
        height: 1600,
        open: (BuildContext c) => showDsDialog<PrivateModeChoice>(c, builder: (_) => const PrivateModeChoiceDialog()),
      ));

  shotTest('SignUp', (WidgetTester t) => shoot(t, 'SignUp', const SignUpScreen(), before: (WidgetTester t) async {
        await _type(t, 'Your name', 'Alex');
        await _type(t, 'Email address', 'alex@example.com');
        await _type(t, 'Password', 'examplepass');
        await _blur(t);
      }));

  Future<void> login(WidgetTester t, String name, {required bool code}) async {
    await ServerConfig.instance.setUrl('https://home.example.com');
    await http.runWithClient(
      () => shoot(t, name, const LoginScreen(), before: (WidgetTester t) async {
        await _type(t, 'Email', 'alex@example.com');
        await _type(t, 'Password', 'examplepass');
        await _blur(t);
        if (code) {
          await _text(t, 'Sign in');
          await _wait(t);
        }
      }),
      () => MockClient((http.Request r) async => http.Response(jsonEncode(<String, String>{'error': '2FA code required'}), 401)),
    );
  }

  shotTest('Login', (WidgetTester t) => login(t, 'Login', code: false));
  shotTest('Login2', (WidgetTester t) => login(t, 'Login2', code: true));

  Future<void> twoFactor(WidgetTester t, String name, int step) => shoot(
        t,
        name,
        TwoFactorScreen(enabled: false, api: _SecurityApi(), openAuthenticator: (_) async => true),
        before: (WidgetTester t) async {
          if (step < 2) return;
          await _type(t, 'Password', 'examplepass');
          await _text(t, 'Continue');
          await _blur(t);
          if (step < 3) return;
          await _type(t, '6-digit code', '123456');
          await _text(t, 'Turn on');
          await _blur(t);
        },
      );
  shotTest('TwoFactor1', (WidgetTester t) => twoFactor(t, 'TwoFactor1', 1));
  shotTest('TwoFactor', (WidgetTester t) => twoFactor(t, 'TwoFactor', 2));
  shotTest('TwoFactor2', (WidgetTester t) => twoFactor(t, 'TwoFactor2', 3));
  shotTest('TwoFactorOff', (WidgetTester t) => shoot(t, 'TwoFactorOff', TwoFactorScreen(enabled: true, api: _SecurityApi())));
  shotTest('ResetPassword', (WidgetTester t) => shoot(t, 'ResetPassword', const ResetPasswordScreen(initialEmail: 'alex@example.com')));

  shotTest('RecoverySetup', (WidgetTester t) => shoot(
        t,
        'RecoverySetup',
        RecoverySetupScreen(service: _PhraseService(), screenSecurity: const _NoScreenSecurity()),
      ));
  for (final (String name, List<String> taps) in <(String, List<String>)>[
    ('RecoverySetupPass', <String>['Add an optional passphrase']),
    ('RecoverySetup2', <String>['Show my 24 words']),
    ('RecoverySetup3', <String>['Show my 24 words', 'I wrote them down', 'Confirm and finish']),
  ]) {
    shotTest(name, (WidgetTester t) => shoot(
          t,
          name,
          RecoverySetupScreen(service: _PhraseService(), screenSecurity: const _NoScreenSecurity()),
          before: (WidgetTester t) async {
            for (final String x in taps) {
              await _text(t, x);
            }
          },
        ));
  }
  shotTest('Restore', (WidgetTester t) => shoot(
        t,
        'Restore',
        RestoreScreen(service: _PhraseService(), screenSecurity: const _NoScreenSecurity()),
      ));

  shotTest('LegacyUpgrade', (WidgetTester t) => shoot(
        t,
        'LegacyUpgrade',
        LegacyUpgradeScreen(
          circle: _family,
          controller: FakeProcessingController(FakeProcessingController.snapshot(legacy: true, assist: false)),
        ),
        height: 980,
      ));
  shotTest('LegacyUpgrade2', (WidgetTester t) async {
    final FakeProcessingController c = FakeProcessingController(FakeProcessingController.snapshot(legacy: true, assist: false));
    await shoot(t, 'LegacyUpgrade2', LegacyUpgradeScreen(circle: _family, controller: _AfterUpgrade(c.snap)), before: (WidgetTester t) async {
      await _tap(t, 'upgrade-understood');
      await _tap(t, 'upgrade-run');
      await t.pump(const Duration(seconds: 5));
      await t.pump(const Duration(seconds: 1));
    });
  });

  // A phone with the motion question and the Android battery page: four steps.
  Future<void> permissions(WidgetTester t, String name, {List<String> taps = const <String>[], int answer = 1}) {
    final TestDefaultBinaryMessenger m = t.binding.defaultBinaryMessenger;
    const MethodChannel plugin = MethodChannel('flutter.baseflow.com/permissions/methods');
    m.setMockMethodCallHandler(plugin, (MethodCall c) async => c.method == 'requestPermissions'
        ? <int, int>{for (final Object? id in c.arguments as List<Object?>) id! as int: answer}
        : 1);
    addTearDown(() => m.setMockMethodCallHandler(plugin, null));
    return shoot(t, name, const PermissionsScreen(), before: (WidgetTester t) async {
      for (final String x in taps) {
        await _text(t, x);
      }
    });
  }

  shotTest('Permissions', (WidgetTester t) => permissions(t, 'Permissions'));
  shotTest('Permissions2', (WidgetTester t) => permissions(t, 'Permissions2', taps: <String>['Not now']));
  shotTest('PermissionsNext', (WidgetTester t) => permissions(t, 'PermissionsNext', taps: <String>['Not now', 'Skip anyway']));

  shotTest('AddLocations', (WidgetTester t) => shoot(
        t,
        'AddLocations',
        const AddLocationsScreen(circleName: 'Family', step: 6),
        before: (WidgetTester t) async {
          await t.tap(find.text('Add').first);
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          Navigator.of(t.element(find.byType(PlacePickerScreen))).pop(const Place(
            id: 'p1',
            name: 'Home',
            icon: Icons.home,
            address: '12 Maple St',
            position: LatLng(40, -75),
            radiusMeters: 200,
            type: 'home',
            alertsOn: true,
          ));
          // Also lets the picker's own requests run out.
          for (int i = 0; i < 10; i++) {
            await _wait(t);
          }
        },
      ));

  shotTest('CreateOrJoin', (WidgetTester t) => shoot(t, 'CreateOrJoin', const CreateOrJoinCircleScreen()));

  NewCircleSetup setup() => NewCircleSetup(
        FakeProcessingController(FakeProcessingController.snapshot(assist: false))
          ..profile = const ServerProfile(known: true, enabled: true, builtin: true),
      );
  shotTest('CreateCircle', (WidgetTester t) => shoot(
        t,
        'CreateCircle',
        CreateCircleScreen(setup: setup()),
        height: 1080,
        before: (WidgetTester t) async {
          await _type(t, 'Family name (optional)', 'Family');
          await _blur(t);
        },
      ));
  for (final (String name, List<String> taps) in <(String, List<String>)>[
    ('CircleCreate', <String>['Temporary', '3 days']),
    ('CircleCreateCustom', <String>['Temporary', 'Custom']),
  ]) {
    shotTest(name, (WidgetTester t) => shoot(
          t,
          name,
          CircleCreateScreen(setup: setup()),
          height: 1400,
          before: (WidgetTester t) async {
            await _blur(t);
            for (final String x in taps) {
              await _text(t, x);
            }
          },
        ));
  }

  Future<void> join(WidgetTester t, String name, InvitePreview preview) => shoot(
        t,
        name,
        JoinCircleScreen(step: 4, initialCode: 'K7M4QX', previewLoader: (_) async => preview),
        before: (WidgetTester t) async {
          await _wait(t);
          await _blur(t);
        },
      );
  shotTest('JoinCircle', (WidgetTester t) =>
      join(t, 'JoinCircle', const InvitePreview(isPrivate: true, serverAssist: true, required: false, defaultServer: true, autoApply: true)));
  shotTest('JoinCircle2', (WidgetTester t) =>
      join(t, 'JoinCircle2', const InvitePreview(isPrivate: true, serverAssist: true, required: true, defaultServer: true)));

  shotTest('KeepAlive', (WidgetTester t) =>
      shoot(t, 'KeepAlive', KeepAliveScreen(collect: () async => _threeToFix()), height: 1288));

  // The light theme and large text, on a few pages that hold most of the pieces.
  for (final (String name, bool dark, double scale) in <(String, bool, double)>[('Light', false, 1), ('Large', true, 2)]) {
    harness.shotTest('$name pages', (WidgetTester t) async {
      await shoot(t, '${name}Welcome', const WelcomeScreen(), pushed: false, dark: dark, textScale: scale);
      await shoot(t, '${name}CircleCreate', CircleCreateScreen(setup: setup()), dark: dark, textScale: scale, height: scale > 1 ? 3400 : 1400,
          before: (WidgetTester t) async {
        await _blur(t);
        await _text(t, 'Temporary');
      });
      await shoot(t, '${name}KeepAlive', KeepAliveScreen(collect: () async => _threeToFix()), dark: dark, textScale: scale, height: scale > 1 ? 3400 : 1288);
      await shoot(t, '${name}Words', RecoverySetupScreen(service: _PhraseService(), screenSecurity: const _NoScreenSecurity()),
          dark: dark, textScale: scale, height: scale > 1 ? 1800 : 844, before: (WidgetTester t) async {
        await t.scrollUntilVisible(find.text('Show my 24 words'), 200, scrollable: find.byType(Scrollable).first);
        await _text(t, 'Show my 24 words');
      });
    });
  }
}

/// The upgrade leaves the server able to open old data, as a real one does.
class _AfterUpgrade extends FakeProcessingController {
  _AfterUpgrade(super.snap);
  @override
  Future<void> upgradeLegacy(String circleId) async {
    snap = FakeProcessingController.snapshot(legacyAccessOpen: true);
  }
}
