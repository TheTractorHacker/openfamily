// A server whose answers a test writes down, reached through the app's real HTTP client.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfamily/services/api_client.dart';
import 'package:openfamily/services/e2ee/e2ee_vault.dart';
import 'package:openfamily/services/offline/offline_cache.dart';
import 'package:openfamily/services/offline/offline_queue.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/services/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ScriptedServer {
  /// 'GET /circles' -> (status, body). Anything not listed answers 404.
  final Map<String, (int, Object?)> answers = <String, (int, Object?)>{};
  final List<String> requests = <String>[];
  final List<Object?> bodies = <Object?>[];
  bool down = false;

  /// Signs the app in to this server with empty storage. Call from setUp.
  Future<void> install({Map<String, Object> prefs = const <String, Object>{}}) async {
    TokenStorage.resetForTest();
    FlutterSecureStorage.setMockInitialValues(<String, String>{'access_token_v2': 'a', 'refresh_token_v2': 'r'});
    SharedPreferences.setMockInitialValues(<String, Object>{'wb_api_base_url': 'https://server.invalid', ...prefs});
    await ServerConfig.instance.load();
    ApiClient.invalidateConfig();
    OfflineQueue.instance = OfflineQueue(storage: MemoryQueueStorage());
    OfflineCache.instance = OfflineCache(vault: MemoryVault());
  }

  Future<T> run<T>(Future<T> Function() body) => http.runWithClient(
      body,
      () => MockClient((http.Request r) async {
            if (down) throw http.ClientException('Connection refused');
            final String path = '/${r.url.path.split('/api/v1/').last}'.replaceFirst('//', '/');
            requests.add('${r.method} $path');
            bodies.add(r.body.isEmpty ? null : jsonDecode(r.body));
            final (int, Object?) a = answers['${r.method} $path'] ?? (404, <String, String>{'error': 'not found'});
            return http.Response(jsonEncode(a.$2), a.$1, headers: <String, String>{'content-type': 'application/json'});
          }));
}

/// Lets real futures (storage, encryption) and the screen move on together.
Future<void> settleReal(WidgetTester t, {int rounds = 20}) async {
  for (int i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// Takes the screen down and lets its last timers end.
Future<void> closeScreen(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 2));
}
