// A reporting key the server refused (password change, remote sign-out) must be
// replaced when the app is next open; otherwise tracking stays silently off.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfamily/services/api_client.dart';
import 'package:openfamily/services/background_credential_store.dart';
import 'package:openfamily/services/device_service.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/services/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> calls;
  int status = 200;
  MockClient server() => MockClient((http.Request r) async {
        calls.add('${r.method} ${r.url.path}');
        return http.Response(jsonEncode(<String, String>{'ingest_key': 'new-key'}), status);
      });

  setUp(() async {
    calls = <String>[];
    status = 200;
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SharedPreferences.setMockInitialValues(<String, Object>{'wb_api_base_url': 'https://example.test'});
    await ServerConfig.instance.load();
    TokenStorage.resetForTest();
    ApiClient.markSessionActive();
    await TokenStorage.saveDeviceId('device-1');
    await BackgroundCredentialStore.saveIngestKey('old-key');
  });

  test('a good key is left alone', () async {
    await http.runWithClient(DeviceService.ensureIngestKey, server);
    expect(calls, isEmpty);
    expect(await BackgroundCredentialStore.readIngestKey(), 'old-key');
  });

  test('a refused key is replaced once', () async {
    await BackgroundCredentialStore.markIngestKeyDoubtful();
    await http.runWithClient(
        () => Future.wait(<Future<void>>[DeviceService.ensureIngestKey(), DeviceService.ensureIngestKey()]), server);
    await http.runWithClient(DeviceService.ensureIngestKey, server);
    expect(calls, <String>['POST /devices/device-1/ingest-key']);
    expect(await BackgroundCredentialStore.readIngestKey(), 'new-key');
    expect(await BackgroundCredentialStore.ingestKeyDoubtful(), isFalse);
  });

  test('when no new key can be fetched the old one stays and the next try asks again', () async {
    await BackgroundCredentialStore.markIngestKeyDoubtful();
    status = 503;
    await http.runWithClient(DeviceService.ensureIngestKey, server);
    expect(await BackgroundCredentialStore.readIngestKey(), 'old-key');
    expect(await BackgroundCredentialStore.ingestKeyDoubtful(), isTrue);
  });
}
