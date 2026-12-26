// Production incident: the server rotated the refresh token, the phone never saved the successor, and days later
// presented the spent token and was signed out. An answer that arrives after the caller gave up (slow network, app
// paused) must still be saved, and a save that failed must be tried again.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfamily/services/api_client.dart';
import 'package:openfamily/services/refresh_lease.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/services/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

String _b64(Map<String, Object> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
String jwt(int iat, String tag) =>
    '${_b64(<String, Object>{'alg': 'none'})}.${_b64(<String, Object>{'iat': iat, 'exp': iat + 100000, 'uid': 'u1', 't': tag})}.sig';

/// Plain preferences whose next [failures] writes of the refresh token do not reach the disk.
class _FlakyPrefs extends InMemorySharedPreferencesStore {
  _FlakyPrefs(Map<String, Object> data) : super.withData(data);
  int failures = 0;
  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (key == 'flutter.wb_session_refresh' && failures > 0) {
      failures--;
      return Future<bool>.value(false);
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final String oldRefresh = jwt(1000, 'old-refresh');
  final String newRefresh = jwt(2000, 'new-refresh');
  final String oldAccess = jwt(1000, 'old-access');
  final String newAccess = jwt(2000, 'new-access');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('late');
    RefreshLease.directory = () => tmp;
    TokenStorage.resetForTest();
    FlutterSecureStorage.setMockInitialValues(<String, String>{'access_token_v2': oldAccess, 'refresh_token_v2': oldRefresh});
    SharedPreferences.setMockInitialValues(<String, Object>{
      'wb_api_base_url': 'https://example.test',
      'wb_session_access': oldAccess,
      'wb_session_refresh': oldRefresh,
    });
    await ServerConfig.instance.load();
    ApiClient.invalidateConfig();
    ApiClient.markSessionActive();
    ApiClient.onSessionExpired = null;
  });

  tearDown(() async {
    ApiClient.refreshWait = const Duration(seconds: 15);
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  test('a refresh answered after the caller gave up is still saved', () async {
    ApiClient.refreshWait = const Duration(milliseconds: 50);
    final http.Client c = MockClient((http.Request r) async {
      if (r.url.path == '/auth/refresh') {
        // A real server never answers with the token it was just given: only the old one rotates here.
        if (!r.body.contains(oldRefresh)) return http.Response('{"error":"unavailable"}', 503);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return http.Response(jsonEncode(<String, String>{'access_token': newAccess, 'refresh_token': newRefresh}), 200);
      }
      return http.Response('{"error":"expired"}', 401);
    });
    await http.runWithClient(() async {
      // A POST: a GET retries a timeout after a random pause, and by then the late answer may already be saved.
      await expectLater(ApiClient.post('/family', body: <String, dynamic>{}), throwsA(isA<ApiException>().having((ApiException e) => e.status, 'status', 0)));
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }, () => c);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect(prefs.getString('wb_session_refresh'), newRefresh);
    expect(await TokenStorage.isSpent(oldRefresh), isTrue);
    expect(await TokenStorage.refreshCandidates(), <String>[newRefresh]);
  });

  test('a write of the plain file that fails is tried again', () async {
    final _FlakyPrefs store = _FlakyPrefs(<String, Object>{'flutter.wb_session_refresh': oldRefresh});
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SharedPreferencesStorePlatform.instance = store;
    store.failures = 1;
    TokenStorage.writeRetryDelays = const <Duration>[Duration(milliseconds: 20)];
    await TokenStorage.saveTokens(access: newAccess, refresh: newRefresh);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect((await store.getAll())['flutter.wb_session_refresh'], newRefresh);
  });
}
