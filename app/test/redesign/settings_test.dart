// Renders of the settings screens for the redesign (see harness.dart). Skipped without OF_SHOTS.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfamily/models/security_models.dart';
import 'package:openfamily/screens/about_screen.dart';
import 'package:openfamily/screens/change_password_screen.dart';
import 'package:openfamily/screens/delete_account_screen.dart';
import 'package:openfamily/screens/diagnostics_screen.dart';
import 'package:openfamily/screens/notification_prefs_screen.dart';
import 'package:openfamily/screens/notification_settings_screen.dart';
import 'package:openfamily/screens/performance_screen.dart';
import 'package:openfamily/screens/privacy_policy_screen.dart';
import 'package:openfamily/screens/profile_screen.dart';
import 'package:openfamily/screens/security_screen.dart';
import 'package:openfamily/screens/sessions_screen.dart';
import 'package:openfamily/screens/settings_screen.dart';
import 'package:openfamily/screens/watch_settings_screen.dart';
import 'package:openfamily/services/api_client.dart';
import 'package:openfamily/services/accent_preference.dart';
import 'package:openfamily/services/app_compat.dart';
import 'package:openfamily/services/diagnostics/diag_model.dart';
import 'package:openfamily/services/e2ee/key_backup.dart';
import 'package:openfamily/services/map_style_preference.dart';
import 'package:openfamily/services/notification_prefs_service.dart';
import 'package:openfamily/services/perf/perf_monitor.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/services/theme_preference.dart';
import 'package:openfamily/services/token_storage.dart';
import 'package:openfamily/services/watch/watch_bridge.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_security_api.dart';
import 'harness.dart';

const String _host = 'home.example.com';

class _Prefs implements NotificationPrefsService {
  @override
  Future<NotificationPrefs> load(String memberId) async =>
      const NotificationPrefs(driving: false, quietStart: '22:00', quietEnd: '07:00');

  @override
  Future<NotificationPrefs> save(String memberId, NotificationPrefs prefs) async => prefs;
}

class _Watch implements WatchTransport {
  @override
  Future<bool> publish(String json, {bool urgent = true}) async => true;
  @override
  Future<bool> clear() async => true;
  @override
  Future<void> allowPublish() async {}
  @override
  Future<WatchLinkStatus> status() async =>
      const WatchLinkStatus(available: true, nodes: 1, names: <String>['Galaxy Watch']);
  @override
  void listen({required Future<void> Function(String json) onCommand, required void Function() onPeerChanged}) {}
}

FakeSecurityApi _api() {
  final DateTime now = DateTime.now();
  SessionInfo s(String id, String ua, Duration used, int signedInDays) => SessionInfo(
        id: id,
        userAgent: ua,
        lastUsedAt: now.subtract(used),
        createdAt: now.subtract(Duration(days: signedInDays)),
        expiresAt: now.add(const Duration(days: 20)),
      );
  return FakeSecurityApi(
    account: const AccountInfo(id: 'u1', email: 'alex@example.com', role: 'admin', totpEnabled: true),
    sessions: <SessionInfo>[
      s('b', 'Orbitly/1.4 Dart/3.5 (ios)', const Duration(hours: 3), 12),
      s('e', 'Mozilla/5.0 (X11; Linux) Firefox/130', const Duration(days: 2), 30),
      s('a', 'Orbitly/1.4 Dart/3.5 (android)', Duration.zero, 24),
      s('c', 'Dart/3.5 (dart:io)', const Duration(days: 12), 60),
    ],
  )..currentId = 'a';
}

DiagFacts _diag() {
  final DateTime now = DateTime.utc(2026, 3, 10, 12);
  return DiagFacts(
    now: now,
    manufacturer: 'Google',
    model: 'Pixel 8',
    osRelease: '15',
    locationService: true,
    locationPermission: 'while_in_use',
    preciseLocation: true,
    notificationsGranted: true,
    ignoringBatteryOptimizations: false,
    backgroundRestricted: false,
    networkOnline: true,
    server: ServerState.ok,
    serverHost: _host,
    lastReportAt: now.subtract(const Duration(minutes: 4)),
    lastSeenAt: now.subtract(const Duration(minutes: 4)),
    outboxPending: 0,
    pushRegistered: true,
    pushTransport: 'fcm',
    lastPushOkAt: now.subtract(const Duration(hours: 2)),
    clockSkew: const Duration(seconds: 1),
    backgroundServiceRunning: true,
  );
}

PerfMonitor _perf() {
  final PerfMonitor m = PerfMonitor.forTest()
    ..recording = true
    ..processAgeAtMainMs = 200
    ..firstFrameFromMainMs = 640;
  m.startupSteps
    ..add(const StartupStep('settings', 42, 0))
    ..add(const StartupStep('session', 118, 0));
  for (int i = 0; i < 2000; i++) {
    m.addFrame(buildMicros: 2100 + (i % 20) * 140, rasterMicros: 2900 + (i % 20) * 140, refreshHz: 120);
  }
  m.currentRoute = 'Map';
  m.addFrame(buildMicros: 28400, rasterMicros: 12100, refreshHz: 120);
  m.currentRoute = 'Settings';
  m.addFrame(buildMicros: 19000, rasterMicros: 9300, refreshHz: 120);
  for (int i = 0; i < 214; i++) {
    m.countBuild('MapScreen');
    if (i < 96) m.countBuild('MemberDock');
  }
  for (int i = 0; i < 320; i++) {
    m.recordWsFrame(applied: i < 301);
    if (i < 188) m.recordWsUiUpdate();
  }
  for (int i = 0; i < 14; i++) {
    m.recordHttp('GET', '/circles', 80 + i * 6, 200);
  }
  m.recordHttp('GET', '/version', 51, 200);
  m.slowest.removeRange(2, m.slowest.length);
  return m;
}

/// The profile has a photo: both photo buttons are there.
bool _photo = false;

http.Response _json(Object body) =>
    http.Response(jsonEncode(body), 200, headers: <String, String>{'content-type': 'application/json'});

Future<http.Response> _server(http.Request r) async {
  switch (r.url.path) {
    case '/version':
      return _json(<String, Object?>{'version': '1.4.0'});
    case '/api/profile':
      return _json(<String, Object?>{
        'id': 'u1', 'name': 'Alex', 'email': 'alex@example.com', 'role': 'admin', //
        'has_avatar': _photo,
      });
    case '/api/profile/avatar':
      return http.Response.bytes(
          base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNYfHbtfwAHOQN8Tcl9OgAAAABJRU5ErkJggg=='),
          200,
          headers: <String, String>{'content-type': 'image/png'});
    case '/me/notifications':
      return _json(<String, Object?>{'show_names': false, 'completed_drives': false});
    case '/me/quiet-hours':
      return _json(<String, Object?>{'quiet_start': '22:00', 'quiet_end': '07:00'});
    case '/circles':
      return _json(<Object>[
        <String, Object?>{'id': 'c1', 'name': 'Family', 'role': 'admin', 'member_count': 4},
      ]);
    case '/circles/c1/silence-alerts':
      return _json(<String, Object?>{'hours': 8, 'disabled': false});
    case '/me/arrival-watch':
      return _json(<String, Object?>{
        'places': <Object>[
          <String, Object?>{'place_id': 'p1', 'place_name': 'Home'},
          <String, Object?>{'place_id': 'p2', 'place_name': 'Work'},
        ],
        'watches': <Object>[
          <String, Object?>{'place_id': 'p2'},
        ],
      });
  }
  return _json(<String, Object?>{});
}

typedef _Build = Widget Function();

/// The picture itself, plus a light one and ones on a narrow phone at normal, 1.3x and 2x text.
void _shot(String name, _Build build, {double height = 844, Future<void> Function(WidgetTester)? before}) {
  Future<void> go(WidgetTester t, String file,
          {bool dark = true, double scale = 1, double? h, double width = 390}) =>
      http.runWithClient(
        () => shoot(t, file, build(), height: h ?? height, width: width, dark: dark, textScale: scale, before: before),
        () => MockClient(_server),
      );
  shotTest(name, (WidgetTester t) => go(t, name));
  shotTest('${name}_light', (WidgetTester t) => go(t, 'variants/${name}_light', dark: false));
  shotTest('${name}_large', (WidgetTester t) async {
    await go(t, 'variants/${name}_large', scale: 2, h: height * 2, width: 360);
    expect(t.takeException(), isNull);
  });
  // A small phone at its real height, at normal and at 1.3x text (the last size with things side by side).
  for (final (String size, double scale) in <(String, double)>[('small', 1), ('small13', 1.3)]) {
    shotTest('${name}_$size', (WidgetTester t) async {
      await go(t, 'variants/${name}_$size', scale: scale, h: 740, width: 360);
      expect(t.takeException(), isNull);
    });
  }
  // The whole page at 1.3x, so that every row is laid out.
  shotTest('${name}_text13', (WidgetTester t) async {
    await go(t, 'variants/${name}_text13', scale: 1.3, h: height * 1.5, width: 360);
    expect(t.takeException(), isNull);
  });
}

Future<void> _type(WidgetTester t, int field, String text) => t.enterText(find.byType(EditableText).at(field), text);

void main() {
  setUp(() async {
    PackageInfo.setMockInitialValues(
        appName: 'Orbitly', packageName: 'test', version: '1.4.0', buildNumber: '1', buildSignature: '');
    resetSettingsServerVersionCache();
    TokenStorage.resetForTest();
    FlutterSecureStorage.setMockInitialValues(<String, String>{'access_token_v2': 'a', 'refresh_token_v2': 'r', //
      'saved_login_email': 'alex@example.com', 'saved_login_password': 'x'});
    SharedPreferences.setMockInitialValues(<String, Object>{
      'wb_api_base_url': 'https://$_host',
      'theme_preference': 'dark',
      'map_style_preference': 'match_app',
      'accent_color': '#8FD400',
      'biometric_auth_enabled': true,
      'app_lock_grace_seconds': 60,
    });
    await ThemePreferenceService.load();
    await MapStylePreferenceService.load();
    await AccentPreferenceService.load();
    AppCompat.state.value = const CompatState(status: CompatStatus.recommended, latest: '1.5.0');
    addTearDown(AppCompat.debugReset);
    await ServerConfig.instance.load();
    ApiClient.invalidateConfig();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/local_auth'),
      (MethodCall c) async => c.method == 'getAvailableBiometrics' ? <String>['fingerprint'] : true,
    );
  });

  _shot('Settings', () => const SettingsScreen(), height: 2700, before: (WidgetTester t) async {
    // On the small phone the row is below the list that is built: that picture is the top of the page.
    if (find.byKey(const Key('settings-advanced')).evaluate().isEmpty) return;
    await t.tap(find.byKey(const Key('settings-advanced')));
  });
  _shot('Profile', () => ProfileScreen(securityApi: _api()), height: 870);
  _shot('Profile_photo', () {
    _photo = true;
    addTearDown(() => _photo = false);
    return ProfileScreen(securityApi: _api());
  }, height: 870);
  _shot(
    'Security',
    () => SecurityScreen(
      api: _api(),
      keyBackup: KeyBackup(store: MemoryPlatformKeyStore(), prefs: MemoryKeyBackupPrefs()),
    ),
  );
  _shot('ChangePassword', () => ChangePasswordScreen(totpEnabled: true, api: _api()));
  _shot('ChangePassword_filled', () => ChangePasswordScreen(totpEnabled: true, api: _api()),
      before: (WidgetTester t) async {
    await _type(t, 0, 'old password');
    await _type(t, 1, 'new password');
    await _type(t, 2, 'new passwor');
  });
  _shot('Sessions', () => SessionsScreen(api: _api()));
  _shot('DeleteAccount', () => DeleteAccountScreen(totpEnabled: true, api: _api()), height: 940);
  _shot('NotificationSettings', () => const NotificationSettingsScreen(), height: 1430);
  _shot('NotificationPrefs',
      () => NotificationPrefsScreen(memberId: 'm1', memberName: 'Sam', service: _Prefs()));
  _shot('Diagnostics', () => DiagnosticsScreen(collect: () async => _diag()), height: 1490);
  _shot('About', () => const AboutScreen());
  _shot('PrivacyPolicy', () => const PrivacyPolicyScreen(), height: 2241);
  _shot('Performance', () => PerformanceScreen(monitor: _perf()), height: 1030);
  _shot('WatchSettings', () {
    return FutureBuilder<WatchBridge>(
      future: () async {
        final WatchBridge b = WatchBridge(transport: _Watch(), supported: true);
        await b.setEnabled(true);
        await b.setShowPrivate(true);
        b.link.value = const WatchLinkStatus(available: true, nodes: 1, names: <String>['Galaxy Watch']);
        return b;
      }(),
      builder: (BuildContext context, AsyncSnapshot<WatchBridge> s) =>
          s.hasData ? WatchSettingsScreen(bridge: s.data) : const SizedBox(),
    );
  });
}
