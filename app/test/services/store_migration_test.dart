// Production bug up to v0.26.51 (Android): "Log out" failed on the first try, phones were signed out at random.
//
// flutter_secure_storage keeps ONE file name and ONE key prefix per engine and replaces them only when a call names
// others (test/support/fake_android_secure_storage.dart). One of the app's stores named none, so it worked in
// whichever file the call before it had used. Now every store names its file, and StoreMigration brings home what
// the old versions left in the wrong one.
//
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfamily/services/api_client.dart';
import 'package:openfamily/services/auth_service.dart';
import 'package:openfamily/services/background_credential_store.dart';
import 'package:openfamily/services/device_service.dart';
import 'package:openfamily/services/e2ee/e2ee_vault.dart';
import 'package:openfamily/services/e2ee/key_backup.dart';
import 'package:openfamily/services/offline/offline_cache.dart';
import 'package:openfamily/services/offline/offline_queue.dart';
import 'package:openfamily/services/pinned_secure_storage.dart';
import 'package:openfamily/services/refresh_lease.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/services/session_diary.dart';
import 'package:openfamily/services/session_gate.dart';
import 'package:openfamily/services/storage_event_log.dart';
import 'package:openfamily/services/storage_self_check.dart';
import 'package:openfamily/services/store_migration.dart';
import 'package:openfamily/services/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../support/fake_android_secure_storage.dart';

// ---- the files of v0.26.51 ---------------------------------------------------

const String unnamed = 'FlutterSecureStorage';
const String oldB = 'openfamily_session_b';
const String oldC = 'openfamily_saved_login';
const String bgFile = 'openfamily_bg_credentials';
const String vaultFile = 'openfamily_e2ee';
const String backup085 = 'of_session_backup';

/// The ones this version has no use for.
const Set<String> oldFiles = <String>{unnamed, oldB, oldC, backup085};
const Map<String, String> prefixOf = <String, String>{
  unnamed: 'VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg',
  oldB: 'sb_',
  oldC: 'sl_',
  bgFile: 'bg_',
  vaultFile: 'e2ee_',
  backup085: 'of_b_',
};

/// A store that passes exactly the options it is given, name or no name.
class RawStorage extends FlutterSecureStorage {
  const RawStorage({super.aOptions});
  @override
  LinuxOptions get lOptions => _AsLinux(aOptions);
}

class _AsLinux extends LinuxOptions {
  const _AsLinux(this.a);
  final AndroidOptions a;
  @override
  Map<String, String> toMap() => a.params;
}

/// The token stores of v0.26.51 reduced to their storage calls, in their order.
class ReleasedStores {
  static const FlutterSecureStorage a = RawStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const FlutterSecureStorage b =
      RawStorage(aOptions: AndroidOptions(sharedPreferencesName: oldB, preferencesKeyPrefix: 'sb_'));
  static const FlutterSecureStorage c =
      RawStorage(aOptions: AndroidOptions(sharedPreferencesName: oldC, preferencesKeyPrefix: 'sl_'));
  static const FlutterSecureStorage bg = RawStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true, sharedPreferencesName: bgFile, preferencesKeyPrefix: 'bg_'));
  static const FlutterSecureStorage vault = RawStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true, sharedPreferencesName: vaultFile, preferencesKeyPrefix: 'e2ee_'));

  static Future<void> _verified(FlutterSecureStorage s, String ak, String rk, String access, String refresh) async {
    for (int attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) await s.delete(key: rk);
      await s.write(key: ak, value: access);
      await s.write(key: rk, value: refresh);
      if (await s.read(key: rk) == refresh && await s.read(key: ak) == access) return;
    }
  }

  static Future<List<String?>> readAll() async => <String?>[
        await a.read(key: 'access_token_v2'),
        await a.read(key: 'refresh_token_v2'),
        await b.read(key: 'session_b_access'),
        await b.read(key: 'session_b_refresh'),
      ];

  static Future<void> save(String access, String refresh) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString('wb_session_access', access);
    await prefs.setString('wb_session_refresh', refresh);
    await Future.wait(<Future<void>>[
      _verified(a, 'access_token_v2', 'refresh_token_v2', access, refresh),
      _verified(b, 'session_b_access', 'session_b_refresh', access, refresh),
    ]);
    await readAll();
    await a.delete(key: 'access_token');
    await a.delete(key: 'refresh_token');
    await syncBackground();
  }

  static Future<void> syncBackground() async {
    final String? device = await a.read(key: 'device_id');
    await bg.write(key: 'api_base_url', value: 'https://example.test');
    if (device != null) await bg.write(key: 'device_id', value: device);
  }

  static Future<void> saveLogin(String email, String password) async {
    await c.write(key: 'saved_login_email', value: email);
    await c.write(key: 'saved_login_password', value: password);
  }

  static Future<void> saveDevice(String id, String key) async {
    await a.write(key: 'device_id', value: id);
    await bg.write(key: 'device_id', value: id);
    await bg.write(key: 'ingest_key', value: key);
  }

  /// Returns what the check at the end still found (empty: signed out).
  static Future<List<String>> signOut() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    SessionDiary.instance.record('clear', 'reason=logout');
    await readAll();
    for (final String k in <String>['access_token_v2', 'refresh_token_v2', 'access_token', 'refresh_token']) {
      await a.delete(key: k);
    }
    await b.delete(key: 'session_b_access');
    await b.delete(key: 'session_b_refresh');
    await prefs.remove('wb_session_access');
    await prefs.remove('wb_session_refresh');
    await c.delete(key: 'saved_login_email');
    await c.delete(key: 'saved_login_password');
    await a.delete(key: 'device_id');
    await a.delete(key: 'profile_photo_path');
    for (final String k in <String>['api_base_url', 'device_id', 'ingest_key', 'ingest_key_doubtful']) {
      await bg.delete(key: k);
    }
    // The offline copies and the waiting updates of the account live in the vault.
    await vault.readAll();
    await vault.write(key: 'offline/v1/queue', value: 'empty');
    return <String?>[
      ...await readAll(),
      await c.read(key: 'saved_login_password'),
      await a.read(key: 'device_id'),
      await bg.read(key: 'api_base_url'),
      await bg.read(key: 'device_id'),
      await bg.read(key: 'ingest_key'),
    ].nonNulls.toList();
  }
}

// ---- tokens --------------------------------------------------------------------

/// A token issued [minutes] ago.
String jwt(int minutes, String tag, {String uid = 'user-1', int lifeDays = 30}) {
  final int iat = DateTime.now().millisecondsSinceEpoch ~/ 1000 - minutes * 60;
  String enc(Map<String, Object> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${enc(<String, Object>{'alg': 'HS256'})}.'
      '${enc(<String, Object>{'iat': iat, 'exp': iat + lifeDays * 86400, 'uid': uid, 'tag': tag})}.sig';
}

const String phoneId = '0b6f5c1e-6d3a-4f0e-9c39-1f2f3a4b5c6d';
const String otherId = '7d0c2a58-1111-4222-8333-444455556666';

/// A blob as the key vault stores it: flag byte 2, then what the Keystore key made of the bytes.
String blob(String text) => base64.encode(<int>[2, ...utf8.encode(text).map((int b) => b ^ 0x5a)]);

/// Where the plain copy of the key vault's blobs is.
const String mirrored = 'e2ee_vault_mirror/live/';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  Duration keystoreAnswers = Duration.zero;
  messenger.setMockMethodCallHandler(const MethodChannel('app.yukams/locator_plugin'), (MethodCall c) async => null);
  messenger.setMockMethodCallHandler(const MethodChannel('app.openfamily/keystore'), (MethodCall c) async {
    if (c.method == 'status') {
      if (keystoreAnswers > Duration.zero) await Future<void>.delayed(keystoreAnswers);
      return <String, dynamic>{'level': 'tee', 'legacyKey': false, 'unlockedDeviceRequired': false, 'userAuthRequired': false};
    }
    return Uint8List.fromList((c.arguments as Uint8List).map((int b) => b ^ 0x5a).toList());
  });

  late FakePhone phone;
  late FakeAndroidSecureStorage engine;
  late Directory tmp;
  int processes = 0;

  /// A phone with nothing on it but plain preferences.
  void newPhone([Map<String, Object> prefs = const <String, Object>{}]) {
    phone = FakePhone();
    SharedPreferencesStorePlatform.instance = FakePhonePrefs(phone, <String, Object>{
      'flutter.wb_api_base_url': 'https://example.test',
      for (final MapEntry<String, Object> e in prefs.entries) 'flutter.${e.key}': e.value,
    });
  }

  /// The app's process ends and a new one starts. Returns its name.
  String startProcess(
      {int losing = 0, int queued = 0, Set<String> unwritten = const <String>{}, Duration limit = const Duration(minutes: 5), Duration? wait}) {
    phone.endProcess(losing: losing, queued: queued, unwritten: unwritten);
    engine = FakeAndroidSecureStorage(phone);
    FlutterSecureStoragePlatform.instance = FakeEngines(engine);
    SharedPreferences.resetStatic();
    TokenStorage.resetForTest();
    SessionDiary.instance.resetForTest();
    StorageEventLog.instance.resetForTest();
    final String name = 'p${++processes}';
    StoreMigration.instance = StoreMigration(process: name, callLimit: limit, maxWait: wait ?? limit);
    return name;
  }

  /// Lets [work] run until it is done, the phone has taken [steps] storage steps, or Android has killed the app
  /// ([FakePhone.killAfter]; then nothing of it runs any more).
  Future<void> run(Future<void> work, {int? steps}) async {
    bool done = false;
    unawaited(work.then((_) => done = true, onError: (_) => done = true));
    while (!done && !phone.dead && (steps == null || phone.steps < steps)) {
      await Future<void>.delayed(Duration.zero);
    }
    if (steps == null) await pumpEventQueue();
  }

  Future<String?> state() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getString('wb_stores_moved');
  }

  void old(String file, String key, String value, {bool plain = false}) {
    final FakePrefsFile f = phone.file(file)..onDisk = true;
    (plain ? f.plain : f.encrypted)['${prefixOf[file]}_$key'] = value;
  }

  String? stored(String file, String key) =>
      phone.files[file]?.encrypted['${prefixOf[file]}_$key'] ?? phone.files[file]?.plain['${prefixOf[file]}_$key'];

  /// Entries where no store of this version ever reads them.
  Map<String, String> strays() => <String, String>{
        for (final MapEntry<String, String> e in phone.dump().entries)
          if (oldFiles.contains(e.key.split('[').first) ||
              (e.key.startsWith('$bgFile[') || e.key.startsWith('$vaultFile[')) &&
                  RegExp(r'__(access_token|refresh_token|profile_photo_path|saved_login|session_b|b_)').hasMatch(e.key) ||
              e.key.startsWith('$vaultFile[') && e.key.endsWith('__device_id') && isServerDeviceId(e.value))
            e.key: e.value,
      };

  /// Starts the app until the move is over, with the same [check] at every start and once more after it.
  Future<void> untilOver(Future<void> Function(String reason) check, {String reason = 'later', int starts = 5}) async {
    for (int i = 1; i <= starts && await state() != 'done'; i++) {
      startProcess();
      await check('$reason, start $i');
      await StoreMigration.instance.finished;
      await check('$reason, start $i, cleaned up');
    }
    expect(await state(), 'done', reason: reason);
    expect(strays(), isEmpty, reason: reason);
    startProcess();
    await check('$reason, after it');
    await StoreMigration.instance.finished;
    expect(engine.used.intersection(oldFiles), isEmpty, reason: '$reason: nobody opens the old files any more');
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('stores');
    RefreshLease.directory = () => tmp;
    PinnedSecureStorage.onAndroid = () => true;
    StoreMigration.exists = (String file) => phone.files[file]?.onDisk ?? false;
    keystoreAnswers = Duration.zero;
    newPhone();
  });

  tearDown(() async {
    PinnedSecureStorage.onAndroid = PinnedSecureStorage.isAndroid;
    StoreMigration.instance = StoreMigration();
    TokenStorage.storeTimeout = const Duration(seconds: 5);
    await tmp.delete(recursive: true);
  });

  group('v0.26.51', () {
    test('a store without a name works in the file of the call before it', () async {
      startProcess();
      await ReleasedStores.vault.write(key: 'identity_seed', value: 'blob');
      await ReleasedStores.a.write(key: 'access_token_v2', value: 'token');
      expect(phone.dump()['$vaultFile[encrypted] e2ee__access_token_v2'], 'token');
      await ReleasedStores.bg.read(key: 'ingest_key');
      expect(await ReleasedStores.a.read(key: 'access_token_v2'), isNull, reason: 'it now looks in another file');
    });

    test('its calls hide the saved login from the store that wrote it', () async {
      startProcess();
      await ReleasedStores.saveLogin('a@b.test', 'secret');
      expect(await ReleasedStores.c.read(key: 'saved_login_password'), 'secret');
      await ReleasedStores.a.read(key: 'device_id');
      expect(await ReleasedStores.c.read(key: 'saved_login_password'), isNull);
      expect(phone.dump()['$oldC[encrypted] sl__saved_login_password'], 'secret');
    });

    test('signing in after a look into the key vault, then signing out: the check finds the token it never deleted', () async {
      startProcess();
      await ReleasedStores.vault.read(key: 'identity_seed'); // the check at the app's start
      final String access = jwt(1, 'access'), refresh = jwt(1, 'refresh');
      await ReleasedStores.save(access, refresh);
      await ReleasedStores.saveLogin('a@b.test', 'secret');
      await ReleasedStores.saveDevice(phoneId, 'key-1');
      expect(await ReleasedStores.signOut(), contains(access));
      expect(phone.dump().values, containsAll(<String>[access, refresh, 'secret']), reason: 'all of it is still on the phone');
    });
  });

  group('one file per store', () {
    test('every secure store in lib names its file and its prefix, and no two share one', () {
      final Map<String, String> files = <String, String>{};
      int stores = 0;
      for (final FileSystemEntity e in Directory('lib').listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        final String src = e.readAsStringSync();
        expect(RegExp(r'(?<!Pinned|class )(?<![A-Za-z_])FlutterSecureStorage\(').allMatches(src), isEmpty,
            reason: '${e.path}: use PinnedSecureStorage');
        stores += 'PinnedSecureStorage('.allMatches(src).length;
        for (final RegExpMatch m in RegExp(r'AndroidOptions\(([^)]*)\)').allMatches(src)) {
          final String options = m.group(1)!;
          final String? file = RegExp(r"sharedPreferencesName: '?([^',\s]+)'?").firstMatch(options)?.group(1);
          final String? prefix = RegExp(r"preferencesKeyPrefix: '?([^',\s]+)'?").firstMatch(options)?.group(1);
          expect(file, isNotNull, reason: '${e.path}: $options');
          expect(prefix, isNotNull, reason: '${e.path}: $options');
          expect(options, contains('resetOnError: false'));
          if (e.path.endsWith('store_migration.dart')) continue; // opens the old files by their old names
          expect(files, isNot(contains(file)), reason: '$file belongs to two stores');
          files[file!] = prefix!;
        }
      }
      expect(files.keys, unorderedEquals(<String>[
        'openfamily_session_a', 'openfamily_session_b2', 'openfamily_saved_login2', //
        bgFile, vaultFile, 'openfamily_key_backup',
      ]));
      expect(stores, greaterThanOrEqualTo(files.length));
      // The plugin moves every entry whose name CONTAINS the prefix: the keysets of the encrypted form must not.
      for (final String prefix in files.values) {
        for (final String reserved in <String>[
          '__androidx_security_crypto_encrypted_prefs_key_keyset__',
          '__androidx_security_crypto_encrypted_prefs_value_keyset__',
          'FlutterSecureSAlgorithmKey',
          'FlutterSecureSAlgorithmStorage',
        ]) {
          expect(reserved.contains(prefix), isFalse, reason: prefix);
        }
      }
    });

    test('iOS and every other platform get the options they always got', () {
      const Map<String, String> plain = <String, String>{'accessibility': 'unlocked', 'accountName': 'flutter_secure_storage_service', 'synchronizable': 'false'};
      for (final FlutterSecureStorage s in <FlutterSecureStorage>[TokenStorage.storeA, TokenStorage.storeB, TokenStorage.storeC]) {
        expect(s.iOptions.params, plain);
      }
      expect(SecureVault.defaultStorage.iOptions.params, SecureVault.iosVaultOptions.params);
      expect(KeychainKeyStore.defaultStorage.iOptions.params,
          <String, String>{'accessibility': 'first_unlock', 'accountName': 'openfamily_key_backup', 'synchronizable': 'false'});
      PinnedSecureStorage.onAndroid = PinnedSecureStorage.isAndroid;
      expect(PinnedSecureStorage.isAndroid(), isFalse);
      expect(TokenStorage.storeA.lOptions.params, isEmpty);
    });

    test('elsewhere the migration does nothing at all', () async {
      PinnedSecureStorage.onAndroid = PinnedSecureStorage.isAndroid;
      old(oldB, 'session_b_refresh', jwt(1, 'r'));
      startProcess();
      await StoreMigration.instance.finished;
      await StoreMigration.instance.settle(StoreItem.values.toSet(), removing: true);
      expect(engine.calls, isEmpty);
      expect(phone.steps, 0);
    });

    test('whatever the stores do at the same time, each keeps to its own file', () async {
      startProcess();
      final Random random = Random(7);
      final SecureVault vault = SecureVault();
      final List<Future<void>> all = <Future<void>>[];
      for (int i = 0; i < 40; i++) {
        final String access = jwt(100 - i, 'a$i'), refresh = jwt(100 - i, 'r$i');
        all.add(switch (random.nextInt(6)) {
          0 => TokenStorage.saveTokens(access: access, refresh: refresh),
          1 => TokenStorage.saveCredentials(email: 'a@b.test', password: 'secret'),
          2 => TokenStorage.saveDeviceId(phoneId),
          3 => vault.write('ck/$i', Uint8List.fromList(<int>[i])),
          4 => BackgroundCredentialStore.saveIngestKey('key-$i'),
          _ => TokenStorage.readDeviceId(),
        });
      }
      await Future.wait(all);
      expect(strays(), isEmpty);
      final Map<String, RegExp> own = <String, RegExp>{
        'openfamily_session_a': RegExp(r'^sa__(access_token_v2|refresh_token_v2|device_id)$'),
        'openfamily_session_b2': RegExp(r'^sb2__session_b_(access|refresh)$'),
        'openfamily_saved_login2': RegExp(r'^sl2__saved_login_(email|password)$'),
        bgFile: RegExp(r'^bg__(api_base_url|device_id|ingest_key)$'),
        vaultFile: RegExp(r'^e2ee__ck/\d+$'),
      };
      for (final String entry in phone.dump().keys) {
        final String file = entry.split('[').first, name = entry.split('] ').last;
        expect(own[file]?.hasMatch(name), isTrue, reason: entry);
      }
      expect(await TokenStorage.clear(reason: 'test'), isA<bool>());
    });
  });

  group('the whole app', () {
    int clock = 0;
    late List<String> requests;
    MockClient server() => MockClient((http.Request r) async {
          requests.add('${r.method} ${r.url.path} ${r.headers['X-Device-Id'] ?? '-'}');
          http.Response json(Object body, int status) =>
              http.Response(jsonEncode(body), status, headers: <String, String>{'content-type': 'application/json'});
          if (r.url.path == '/auth/login' || r.url.path == '/auth/refresh') {
            clock--;
            return json(<String, String>{'access_token': jwt(clock, 'a$clock'), 'refresh_token': jwt(clock, 'r$clock')}, 200);
          }
          if (r.url.path == '/devices') return json(<String, String>{'id': phoneId, 'ingest_key': 'key-$clock'}, 201);
          return json(<String, Object>{}, 200);
        });

    /// main.dart: the housekeeping next to the session check.
    Future<SessionGateResult> open() async {
      startProcess();
      StorageSelfCheck.resetForTest();
      OfflineCache.instance = OfflineCache(vault: SecureVault());
      OfflineQueue.instance = OfflineQueue(storage: VaultQueueStorage(SecureVault()));
      await ServerConfig.instance.load();
      ApiClient.invalidateConfig();
      ApiClient.markSessionActive();
      ApiClient.onSessionExpired = null;
      final Future<SessionGateResult> gate = ApiClient.checkSession();
      await BackgroundCredentialStore.migrateLegacyPrefs();
      await TokenStorage.removeLegacyProfilePhotoPath();
      final Future<void> check = SecureVault().migrateLegacy().then((_) => StorageSelfCheck.runOnce());
      await BackgroundCredentialStore.sync(
          apiBaseUrl: ServerConfig.instance.apiBaseUrl, deviceId: await TokenStorage.readDeviceId() ?? '');
      await check;
      return gate;
    }

    Future<void> use() async {
      await DeviceService.ensureRegistered();
      await DeviceService.ensureIngestKey();
      await OfflineCache.instance.write('people', <String>['Anna']);
      await ApiClient.get('/family');
    }

    setUp(() {
      clock = 500;
      requests = <String>[];
    });

    for (final Duration slow in const <Duration>[Duration.zero, Duration(milliseconds: 60)]) {
      test('sign in, use it, sign out: the first try works and leaves nothing behind (Keystore answers after $slow)', () async {
        keystoreAnswers = slow;
        await http.runWithClient(() async {
          expect(await open(), SessionGateResult.none);
          await AuthService.login(identifier: 'a@b.test', password: 'secret');
          await SecureVault().write('identity_seed', Uint8List.fromList(List<int>.generate(32, (int i) => i)));
          await SecureVault().write('device_id', Uint8List.fromList(utf8.encode('key-owner')));
          await use();
          expect(await open(), SessionGateResult.valid);
          await use();
          expect(utf8.decode((await SecureVault().read('device_id'))!), 'key-owner');
          expect(await BackgroundCredentialStore.readDeviceId(), phoneId);
          expect(await TokenStorage.readCredentials(), isNotNull);

          await AuthService.logout();
          final String left = phone.dump().entries.map((MapEntry<String, String> e) => '${e.key}=${e.value}').join('\n');
          expect(left, isNot(matches(RegExp(r'secret|a@b\.test|eyJ|' + phoneId))));
          expect(await SecureVault().read('identity_seed'), hasLength(32), reason: 'the key stays');
          expect(await open(), SessionGateResult.none);
        }, server);
        // The key vault's note is never sent as the id of this phone.
        expect(requests.map((String r) => r.split(' ').last).toSet(), <String>{'-', phoneId});
      });

      test('v0.26.51 signed in, the update, sign out: the first try works (Keystore answers after $slow)', () async {
        keystoreAnswers = slow;
        startProcess();
        await ReleasedStores.vault.write(key: 'identity_seed', value: blob('12345678901234567890123456789012'));
        await ReleasedStores.save(jwt(clock, 'access'), jwt(clock, 'refresh'));
        await ReleasedStores.saveLogin('a@b.test', 'secret');
        await ReleasedStores.saveDevice(phoneId, 'key-1');
        await ReleasedStores.vault.read(key: 'device_id');
        await ReleasedStores.syncBackground();
        await http.runWithClient(() async {
          expect(await open(), SessionGateResult.valid);
          expect((await TokenStorage.readCredentials())?.password, 'secret');
          await use();
          await AuthService.logout();
          await StoreMigration.instance.finished;
          final String left = phone.dump().entries.map((MapEntry<String, String> e) => '${e.key}=${e.value}').join('\n');
          expect(left, isNot(matches(RegExp(r'secret|a@b\.test|eyJ|' + phoneId))));
          expect(await open(), SessionGateResult.none);
          expect(requests, isNot(contains(startsWith('POST /auth/login'))));
        }, server);
      });
    }

    test('a refused session comes back with the saved login that v0.26.51 had hidden from itself', () async {
      startProcess();
      await ReleasedStores.save(jwt(clock, 'access', lifeDays: 0), jwt(clock, 'refresh'));
      await ReleasedStores.saveLogin('a@b.test', 'secret');
      await ReleasedStores.syncBackground();
      expect(await ReleasedStores.c.read(key: 'saved_login_password'), isNull);
      final MockClient refuses = MockClient((http.Request r) async {
        requests.add(r.url.path);
        if (r.url.path == '/auth/login') {
          expect(jsonDecode(r.body), containsPair('password', 'secret'));
          return http.Response(jsonEncode(<String, String>{'access_token': jwt(1, 'a'), 'refresh_token': jwt(1, 'r')}), 200);
        }
        return http.Response('{"error":"invalid refresh token"}', 401);
      });
      expect(await http.runWithClient(() => open(), () => refuses), SessionGateResult.valid);
      expect(requests, <String>['/auth/refresh', '/auth/login']);
    });

    test('a saved login of somebody else who used this phone never takes it over', () async {
      final String mine = jwt(clock, 'refresh', uid: 'user-2'), theirs = jwt(1, 'a', uid: 'user-1');
      newPhone(<String, Object>{'wb_session_access': jwt(clock, 'access', uid: 'user-2', lifeDays: 0), 'wb_session_refresh': mine});
      old(oldC, 'saved_login_email', 'first@b.test');
      old(oldC, 'saved_login_password', 'first');
      String? ended;
      final MockClient c = MockClient((http.Request r) async {
        requests.add(r.url.path);
        if (r.url.path == '/auth/login') {
          return http.Response(jsonEncode(<String, String>{'access_token': theirs, 'refresh_token': jwt(1, 'r', uid: 'user-1')}), 200);
        }
        if (r.url.path == '/auth/logout') {
          ended = r.headers['Authorization'];
          return http.Response('{}', 200);
        }
        return http.Response('{"error":"invalid refresh token"}', 401);
      });
      expect(await http.runWithClient(() => open(), () => c), SessionGateResult.expired);
      expect(requests, <String>['/auth/refresh', '/auth/login', '/auth/logout']);
      expect(ended, 'Bearer $theirs');
      expect(await TokenStorage.heldUserId(), 'user-2');
      expect(await TokenStorage.readCredentials(), isNull);
      expect(phone.dump().values, isNot(contains('first')));
    });
  });

  group('the session', () {
    final String access = jwt(3, 'access'), refresh = jwt(3, 'refresh');

    Future<void> expectPair(String reason) async {
      expect(await TokenStorage.readRefreshToken(), refresh, reason: reason);
      expect(await TokenStorage.readAccessToken(), access, reason: reason);
    }

    for (final String file in prefixOf.keys) {
      for (final bool plain in <bool>[false, true]) {
        test('is found in $file${plain ? ' (plain form)' : ''} when nothing else has it', () async {
          old(file, 'access_token_v2', access, plain: plain);
          old(file, 'refresh_token_v2', refresh, plain: plain);
          old(bgFile, 'ingest_key', 'key-1');
          await untilOver(expectPair);
        });
      }
    }

    test('is found under every name it ever had', () async {
      for (final (String file, String a, String r) in <(String, String, String)>[
        (unnamed, 'access_token', 'refresh_token'),
        (oldB, 'session_b_access', 'session_b_refresh'),
        (backup085, 'b_access_token', 'b_refresh_token'),
      ]) {
        newPhone();
        old(file, a, access);
        old(file, r, refresh);
        old(bgFile, 'ingest_key', 'key-1');
        await untilOver(expectPair, reason: file);
      }
    });

    test('the newest copy wins, wherever its two halves are', () async {
      newPhone(<String, Object>{'wb_session_access': jwt(90, 'a1'), 'wb_session_refresh': jwt(90, 'r1')});
      old(unnamed, 'refresh_token_v2', jwt(200, 'r0'));
      old(oldB, 'session_b_refresh', jwt(60, 'r2'));
      old(oldB, 'session_b_access', jwt(60, 'a2'));
      old(vaultFile, 'access_token_v2', access);
      old(oldC, 'refresh_token_v2', refresh);
      await untilOver((String reason) async {
        await expectPair(reason);
        expect(await TokenStorage.refreshCandidates(), <String>[refresh], reason: 'no older token may ever be presented');
      });
    });

    test('a newer plain copy stays, and what the phone has used up or what has run out never comes back', () async {
      final String held = jwt(30, 'held'), used = jwt(5, 'used');
      newPhone(<String, Object>{
        'wb_session_access': jwt(30, 'a'),
        'wb_session_refresh': held,
        'wb_spent_refresh': <String>[SessionDiary.shortHash(used)],
      });
      old(unnamed, 'refresh_token_v2', jwt(31, 'older'));
      old(oldB, 'session_b_refresh', used);
      old(vaultFile, 'refresh_token_v2', jwt(20, 'run out', lifeDays: 0));
      startProcess();
      expect(await TokenStorage.readRefreshToken(), held);
      await StoreMigration.instance.finished;
      expect(strays(), isEmpty, reason: 'the plain copy was there before: nothing to wait for');
      await untilOver((String reason) async => expect(await TokenStorage.readRefreshToken(), held, reason: reason));
    });

    test('a later token of somebody else never takes over: the clock of the other server was ahead', () async {
      final String held = jwt(30, 'held');
      newPhone(<String, Object>{'wb_session_access': jwt(30, 'a'), 'wb_session_refresh': held});
      old(vaultFile, 'access_token_v2', jwt(-60, 'a2', uid: 'user-2'));
      old(vaultFile, 'refresh_token_v2', jwt(-60, 'r2', uid: 'user-2'));
      await untilOver((String reason) async => expect(await TokenStorage.readRefreshToken(), held, reason: reason));
    });

    group('after a sign-out in an old version nothing comes back', () {
      final Map<String, void Function()> signedOut = <String, void Function()>{
        'the background key is gone': () {},
        'the session ran out and the phone went on reporting': () {
          old(bgFile, 'ingest_key', 'key-1');
          keep(phone, 'flutter.wb_bg_kept_for_user', 'user-1');
        },
        'the diary says so': () {
          old(bgFile, 'ingest_key', 'key-1');
          keep(phone, 'flutter.session_diary_v1',
              <String>['2026-12-20T10:00:00.000Z save refresh=1', '2026-12-20T11:00:00.000Z clear reason=logout']);
        },
      };
      signedOut.forEach((String why, void Function() prepare) {
        test(why, () async {
          old(oldB, 'session_b_access', access);
          old(oldB, 'session_b_refresh', refresh);
          old(vaultFile, 'access_token_v2', access);
          old(oldC, 'saved_login_email', 'a@b.test');
          old(oldC, 'saved_login_password', 'secret');
          prepare();
          await untilOver((String reason) async {
            expect(await TokenStorage.hasStoredSession(), isFalse, reason: reason);
            expect(await TokenStorage.readCredentials(), isNull, reason: '$reason: it would sign the person in again');
            await StoreMigration.instance.finished;
            expect(strays(), isEmpty, reason: '$reason: gone at the first look');
          });
        });
      });

      test('the released sign-out itself, wherever the token ended up', () async {
        for (final FlutterSecureStorage before in <FlutterSecureStorage>[
          ReleasedStores.vault, ReleasedStores.bg, ReleasedStores.b, ReleasedStores.c, //
        ]) {
          newPhone();
          startProcess();
          await before.read(key: 'x');
          await ReleasedStores.save(access, refresh);
          await ReleasedStores.saveLogin('a@b.test', 'secret');
          await ReleasedStores.saveDevice(phoneId, 'key-1');
          await before.read(key: 'x');
          await ReleasedStores.syncBackground();
          await ReleasedStores.signOut();
          await untilOver((String reason) async {
            expect(await TokenStorage.hasStoredSession(), isFalse, reason: reason);
            expect(await TokenStorage.readCredentials(), isNull, reason: reason);
            expect(await TokenStorage.readDeviceId(), isNull, reason: reason);
          });
          final Iterable<String> left = phone.dump().values;
          for (final String gone in <String>[access, refresh, 'secret', 'a@b.test', phoneId]) {
            expect(left, isNot(contains(gone)));
          }
        }
      });
    });
  });

  group('the saved login', () {
    final Map<String, Object> signedIn = <String, Object>{'wb_session_access': jwt(9, 'a'), 'wb_session_refresh': jwt(9, 'r')};

    /// The password found at every start, null for none.
    Future<void> expectPassword(String? password, {Map<String, Object> prefs = const <String, Object>{}, bool plain = false}) async {
      newPhone(<String, Object>{...signedIn, ...prefs});
      old(oldC, 'saved_login_email', 'a@b.test', plain: plain);
      old(oldC, 'saved_login_password', 'secret', plain: plain);
      await untilOver((String reason) async => expect((await TokenStorage.readCredentials())?.password, password, reason: reason));
    }

    test('is found again, hidden or not', () async {
      await expectPassword('secret');
      await expectPassword('secret', plain: true);
    });

    test('the visible copy is the newer one', () async {
      newPhone(signedIn);
      old(oldC, 'saved_login_email', 'a@b.test');
      old(oldC, 'saved_login_password', 'old password');
      old(oldC, 'saved_login_email', 'a@b.test', plain: true);
      old(oldC, 'saved_login_password', 'secret', plain: true);
      await untilOver((String reason) async => expect((await TokenStorage.readCredentials())?.password, 'secret', reason: reason));
    });

    test('stays gone when it was meant to be: switched off, two-factor, switched off and on again', () async {
      await expectPassword(null, prefs: <String, Object>{'keep_signed_in_on_device': false});
      await expectPassword(null, prefs: <String, Object>{'last_login_used_two_factor': true});
      await expectPassword(null, prefs: <String, Object>{
        'session_diary_v1': <String>['2026-12-20T10:00:00.000Z keep_signed_in off', '2026-12-20T10:00:05.000Z keep_signed_in on'],
      });
    });

    test('one saved by this version is never written over', () async {
      newPhone(signedIn);
      old(oldC, 'saved_login_email', 'a@b.test');
      old(oldC, 'saved_login_password', 'old password');
      startProcess();
      await TokenStorage.saveCredentials(email: 'a@b.test', password: 'new password');
      await untilOver(
          (String reason) async => expect((await TokenStorage.readCredentials())?.password, 'new password', reason: reason));
    });

    test('refused by the server or switched off in this version: gone at once, and for good', () async {
      for (final bool switchedOff in <bool>[false, true]) {
        newPhone(signedIn);
        old(oldC, 'saved_login_email', 'a@b.test');
        old(oldC, 'saved_login_password', 'secret');
        startProcess();
        expect(await TokenStorage.readCredentials(), isNotNull);
        await StoreMigration.instance.finished;
        expect(strays(), hasLength(2), reason: 'the new copy may not be on the disk yet');
        if (switchedOff) {
          await TokenStorage.setKeepSignedIn(false);
          await TokenStorage.setKeepSignedIn(true);
        } else {
          await TokenStorage.clearSavedCredentials();
        }
        await StoreMigration.instance.finished;
        expect(phone.dump().values, isNot(contains('secret')));
        await untilOver((String reason) async => expect(await TokenStorage.readCredentials(), isNull, reason: reason));
      }
    });
  });

  group("this phone's id", () {
    final Map<String, Object> signedIn = <String, Object>{'wb_session_access': jwt(9, 'a'), 'wb_session_refresh': jwt(9, 'r')};

    Future<void> expectId(String? id, String reason) async {
      expect(await TokenStorage.readDeviceId(), id, reason: reason);
      expect(await BackgroundCredentialStore.readDeviceId(), id, reason: reason);
    }

    test('comes from the background store, which always had its own file', () async {
      newPhone(signedIn);
      old(bgFile, 'device_id', phoneId);
      old(bgFile, 'ingest_key', 'key-1');
      old(oldC, 'device_id', otherId);
      await untilOver((String reason) => expectId(phoneId, reason));
    });

    test("the key vault's note copied over it is replaced by the id another file still has", () async {
      newPhone(<String, Object>{...signedIn, '${mirrored}device_id': blob('key-owner')});
      old(bgFile, 'device_id', blob('key-owner'));
      old(bgFile, 'ingest_key', 'key-1');
      old(oldC, 'device_id', phoneId);
      old(vaultFile, 'device_id', blob('key-owner'));
      startProcess();
      // The background isolate may be the first to run after the update.
      expect(await BackgroundCredentialStore.readDeviceId(), phoneId);
      expect(await BackgroundCredentialStore.readIngestKey(), 'key-1');
      expect(await BackgroundCredentialStore.ingestKeyDoubtful(), isFalse);
      await untilOver((String reason) => expectId(phoneId, reason));
      expect(stored(vaultFile, 'device_id'), blob('key-owner'));
    });

    test('with no good copy left the phone registers again and gets a new background key', () async {
      newPhone(signedIn);
      old(bgFile, 'device_id', blob('key-owner'));
      old(bgFile, 'ingest_key', 'key-1');
      await untilOver((String reason) async {
        await expectId(null, reason);
        expect(await BackgroundCredentialStore.ingestKeyDoubtful(), isTrue, reason: reason);
      });
    });

    test('two different ones and none in the background store: neither is taken', () async {
      newPhone(signedIn);
      old(unnamed, 'device_id', otherId);
      old(oldB, 'device_id', phoneId);
      await untilOver((String reason) => expectId(null, reason));
    });

    test('stays when the session only ran out, before the update or after it: the phone goes on reporting', () async {
      for (final bool before in <bool>[true, false]) {
        newPhone(before ? <String, Object>{'wb_bg_kept_for_user': 'user-1'} : signedIn);
        old(bgFile, 'device_id', phoneId);
        old(bgFile, 'ingest_key', 'key-1');
        old(oldB, 'device_id', phoneId);
        startProcess();
        if (!before) await TokenStorage.clear(reason: 'refresh rejected', keepOfflineData: true);
        await untilOver((String reason) async {
          await expectId(phoneId, reason);
          expect(await BackgroundCredentialStore.readIngestKey(), 'key-1', reason: reason);
          expect(await TokenStorage.hasStoredSession(), isFalse, reason: reason);
        });
      }
    });

    test('of somebody else, or one the server no longer knows, never comes back', () async {
      for (final Future<void> Function() change in <Future<void> Function()>[
        TokenStorage.clearDeviceId,
        () => TokenStorage.saveTokens(access: jwt(1, 'a', uid: 'user-2'), refresh: jwt(1, 'r', uid: 'user-2')),
      ]) {
        newPhone(<String, Object>{'wb_bg_kept_for_user': 'user-1'});
        old(bgFile, 'device_id', phoneId);
        old(oldB, 'device_id', phoneId);
        startProcess();
        await expectId(phoneId, 'before');
        await change();
        await StoreMigration.instance.finished;
        expect(phone.dump().values, isNot(contains(phoneId)));
        await untilOver((String reason) => expectId(null, reason));
      }
    });
  });

  group('the end-to-end keys', () {
    final Map<String, String> keys = <String, String>{
      'identity_seed': blob('12345678901234567890123456789012'),
      'identity_user': blob('user-1'),
      'ck/circle/1': blob('circle key'),
      'sk/circle/1': blob('server key'),
      'offline/v1/people': blob('[]'),
    };

    test("stay exactly as they are, and the vault's note is right although a phone id lies over it", () async {
      newPhone(<String, Object>{
        'wb_session_access': jwt(9, 'a'),
        'wb_session_refresh': jwt(9, 'r'),
        '${mirrored}device_id': blob('key-owner'),
      });
      keys.forEach((String k, String v) => old(vaultFile, k, v));
      old(vaultFile, 'device_id', phoneId);
      old(vaultFile, 'access_token_v2', jwt(9, 'a'));
      old(vaultFile, 'profile_photo_path', '/gallery/1.jpg');
      await untilOver((String reason) async {
        // The vault first: it must leave the only copy of the id alone.
        expect(utf8.decode((await SecureVault().read('device_id'))!), 'key-owner', reason: reason);
        expect(await TokenStorage.readDeviceId(), phoneId, reason: reason);
        keys.forEach((String k, String v) => expect(stored(vaultFile, k), v, reason: '$reason: $k'));
      });
      expect(stored(vaultFile, 'device_id'), blob('key-owner'), reason: 'back in its place');
    });

    test('without a mirror the note is missing, never garbage, and nothing else changes', () async {
      keys.forEach((String k, String v) => old(vaultFile, k, v));
      old(vaultFile, 'device_id', phoneId);
      await untilOver((String reason) async {
        expect(await SecureVault().read('device_id'), isNull, reason: reason);
        keys.forEach((String k, String v) => expect(stored(vaultFile, k), v, reason: '$reason: $k'));
      });
    });
  });

  // A phone on which the old versions did their worst: every value sits somewhere else, some twice.
  final String newest = jwt(4, 'newest refresh'), newestAccess = jwt(4, 'newest access');
  void messyPhone({bool plainLogin = false}) {
    newPhone(<String, Object>{
      'wb_session_access': jwt(90, 'a1'),
      'wb_session_refresh': jwt(90, 'r1'),
      'install_id': 'install-1',
      '${mirrored}device_id': blob('key-owner'),
      '${mirrored}identity_seed': blob('12345678901234567890123456789012'),
    });
    old(unnamed, 'refresh_token_v2', jwt(300, 'r0'));
    old(unnamed, 'profile_photo_path', '/gallery/1.jpg');
    old(oldB, 'session_b_access', jwt(90, 'a1'), plain: true);
    old(oldB, 'session_b_refresh', jwt(90, 'r1'), plain: true);
    old(oldB, 'session_b_refresh', jwt(200, 'r00'));
    old(oldB, 'refresh_token_v2', newest);
    old(oldC, 'saved_login_email', 'a@b.test', plain: plainLogin);
    old(oldC, 'saved_login_password', 'secret', plain: plainLogin);
    old(oldC, 'device_id', phoneId);
    old(bgFile, 'api_base_url', 'https://example.test');
    old(bgFile, 'ingest_key', 'key-1');
    old(bgFile, 'device_id', blob('key-owner'));
    old(vaultFile, 'identity_seed', blob('12345678901234567890123456789012'));
    old(vaultFile, 'ck/circle/1', blob('circle key'));
    old(vaultFile, 'access_token_v2', newestAccess);
    old(vaultFile, 'device_id', phoneId);
  }

  Future<void> expectAllHome(String reason, {String? orRefresh}) async {
    expect(await TokenStorage.readRefreshToken(), anyOf(newest, orRefresh ?? newest), reason: reason);
    if (orRefresh == null) expect(await TokenStorage.readAccessToken(), newestAccess, reason: reason);
    final ({String email, String password})? login = await TokenStorage.readCredentials();
    expect((login?.email, login?.password), ('a@b.test', 'secret'), reason: reason);
    expect(await TokenStorage.readDeviceId(), phoneId, reason: reason);
    expect(await BackgroundCredentialStore.readDeviceId(), phoneId, reason: reason);
    expect(await BackgroundCredentialStore.readIngestKey(), 'key-1', reason: reason);
    expect(await BackgroundCredentialStore.readApiBaseUrl(), 'https://example.test', reason: reason);
    final SecureVault vault = SecureVault();
    expect(utf8.decode((await vault.read('identity_seed'))!), '12345678901234567890123456789012', reason: reason);
    expect(utf8.decode((await vault.read('ck/circle/1'))!), 'circle key', reason: reason);
    expect(utf8.decode((await vault.read('device_id'))!), 'key-owner', reason: reason);
  }

  /// How many storage steps one look at the messy phone takes, after [starts] others.
  Future<int> stepsOfLook(int starts) async {
    messyPhone();
    for (int i = 0; i <= starts; i++) {
      startProcess();
      await StoreMigration.instance.finished;
    }
    return phone.steps;
  }

  /// What had not reached the disk when the process ended: see [FakePhone.endProcess].
  const Set<String> newFiles = <String>{'openfamily_session_a', 'openfamily_session_b2', 'openfamily_saved_login2'};
  const List<(int, int, Set<String>)> losses = <(int, int, Set<String>)>[
    (0, 0, <String>{}),
    (3, 3, <String>{}),
    (1, 1000, <String>{}),
    (1000, 1000, <String>{}),
    (0, 0, <String>{...newFiles, bgFile}),
    (0, 0, <String>{...oldFiles, vaultFile}),
  ];

  group('the move', () {
    test('copies at one start, deletes at the next, finds nothing left to do at the third, and never looks again', () async {
      messyPhone();
      final Map<String, String> before = strays();
      expect(before, hasLength(11));
      final String first = startProcess();
      await expectAllHome('first start');
      await StoreMigration.instance.finished;
      expect(await state(), first);
      // The session was in the plain copy before, if an older one; the rest has no copy yet that is surely on the disk.
      expect(strays().length, greaterThan(4));
      final String second = startProcess();
      await expectAllHome('second start');
      await StoreMigration.instance.finished;
      expect(await state(), second);
      expect(strays(), isEmpty);
      startProcess();
      await expectAllHome('third start');
      await StoreMigration.instance.finished;
      expect(await state(), 'done');
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((String k) => k.startsWith('wb_stores_')), <String>['wb_stores_moved']);
      startProcess();
      await expectAllHome('fourth start');
      await StoreMigration.instance.finished;
      expect(engine.used.intersection(oldFiles), isEmpty);
    });

    test('a new install has nothing to look for and creates none of the old files', () async {
      startProcess();
      expect(await TokenStorage.hasStoredSession(), isFalse);
      await StoreMigration.instance.finished;
      expect(await state(), 'done');
      expect(phone.files.keys.toSet().intersection(prefixOf.keys.toSet()), isEmpty);
    });

    for (int before = 0; before < 3; before++) {
      test('killed after any step of start ${before + 1}, whatever had reached the disk: nothing is lost', () async {
        final int all = await stepsOfLook(before);
        expect(all, greaterThan(before == 0 ? 30 : 15));
        for (int n = 1; n <= all; n++) {
          for (final (int losing, int queued, Set<String> unwritten) in losses) {
            messyPhone(plainLogin: n.isOdd);
            for (int i = 0; i < before; i++) {
              startProcess();
              await StoreMigration.instance.finished;
            }
            startProcess();
            phone.killAfter = n;
            await run(StoreMigration.instance.finished);
            startProcess(losing: losing, queued: queued, unwritten: unwritten);
            await untilOver(expectAllHome, reason: 'killed after step $n of $all, $losing of $queued writes lost, none in $unwritten');
          }
        }
      }, timeout: const Timeout(Duration(minutes: 5)));
    }

    test('killed while the app already writes to the new files', () async {
      TokenStorage.storeTimeout = const Duration(minutes: 5);
      final String access = jwt(0, 'fresh access'), refresh = jwt(0, 'fresh refresh');
      Future<void> use() async {
        await TokenStorage.readRefreshToken();
        await TokenStorage.saveTokens(access: access, refresh: refresh);
      }

      messyPhone();
      startProcess();
      // As the app does before anything else: saving a session hands the address to the background isolate. (CI runs
      // the tests in shards, so no other test can be relied on to have loaded it.)
      await ServerConfig.instance.load();
      await use();
      await StoreMigration.instance.finished;
      final int all = phone.steps;
      for (int n = 20; n <= all; n++) {
        for (final (int losing, int queued, Set<String> unwritten) in losses) {
          messyPhone();
          startProcess();
          phone.killAfter = n;
          await run(use());
          startProcess(losing: losing, queued: queued, unwritten: unwritten);
          await untilOver((String reason) => expectAllHome(reason, orRefresh: refresh),
              reason: 'killed after step $n of $all, $losing of $queued writes lost, none in $unwritten');
        }
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('killed again and again', () async {
      final Random random = Random(11);
      for (int round = 0; round < 80; round++) {
        messyPhone(plainLogin: round.isEven);
        for (int p = 1; p <= 4; p++) {
          final int losing = random.nextInt(12);
          startProcess(losing: losing, queued: losing + random.nextInt(40));
          phone.killAfter = 1 + random.nextInt(70);
          await run(StoreMigration.instance.finished);
        }
        final int losing = random.nextInt(12);
        startProcess(losing: losing, queued: losing + random.nextInt(40));
        await untilOver(expectAllHome, reason: 'round $round');
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('only what the app removed goes early: the rest still waits until its copy is surely on the disk', () async {
      messyPhone();
      startProcess();
      await StoreMigration.instance.finished;
      await TokenStorage.clearSavedCredentials();
      await StoreMigration.instance.finished;
      expect(phone.dump().values, isNot(contains('secret')));
      startProcess(unwritten: <String>{...newFiles, bgFile});
      expect(await TokenStorage.readDeviceId(), phoneId);
      expect(await TokenStorage.readCredentials(), isNull);
    });

    test('two isolates at once: one moves, the other waits, both see everything', () async {
      messyPhone();
      final String process = startProcess();
      final FakeAndroidSecureStorage background = FakeAndroidSecureStorage(phone);
      final StoreMigration other = StoreMigration(process: process);
      final Future<void> there = runZoned(() => other.finished, zoneValues: <Object, Object>{#engine: background});
      await expectAllHome('both');
      await there;
      await StoreMigration.instance.finished;
      expect(<bool>[
        for (final FakeAndroidSecureStorage e in <FakeAndroidSecureStorage>[engine, background])
          e.used.intersection(oldFiles).isNotEmpty,
      ], unorderedEquals(<bool>[true, false]));
      expect(await state(), process);
      await untilOver(expectAllHome);
    });

    test('new tokens saved meanwhile stay, and so does a new saved login', () async {
      final int all = await stepsOfLook(0);
      final String access = jwt(0, 'fresh access'), refresh = jwt(0, 'fresh refresh');
      for (int n = 0; n <= all; n++) {
        messyPhone();
        startProcess();
        final Future<void> finished = StoreMigration.instance.finished;
        await run(finished, steps: n);
        await TokenStorage.saveTokens(access: access, refresh: refresh);
        await TokenStorage.saveCredentials(email: 'a@b.test', password: 'changed');
        await finished;
        await untilOver((String reason) async {
          expect(await TokenStorage.readRefreshToken(), refresh, reason: reason);
          expect(await TokenStorage.readAccessToken(), access, reason: reason);
          expect((await TokenStorage.readCredentials())?.password, 'changed', reason: reason);
        }, reason: 'saved at step $n');
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    Future<void> expectSignedOut(String reason) async {
      expect(await TokenStorage.hasStoredSession(), isFalse, reason: reason);
      expect(await TokenStorage.readCredentials(), isNull, reason: reason);
      expect(await TokenStorage.readDeviceId(), isNull, reason: reason);
      expect(await BackgroundCredentialStore.readDeviceId(), isNull, reason: reason);
    }

    Future<void> expectNoTrace(String reason) async {
      await expectSignedOut(reason);
      final Iterable<String> left = phone.dump().values;
      for (final String gone in <String>['secret', 'a@b.test', newest, newestAccess, phoneId]) {
        expect(left, isNot(contains(gone)), reason: '$reason: gone at once, not at the next start');
      }
      await untilOver(expectSignedOut, reason: reason);
    }

    for (final Duration wait in const <Duration>[Duration(minutes: 5), Duration(microseconds: 1)]) {
      test('a sign-out at any step of the move${wait < const Duration(seconds: 1) ? ', too slow to wait for' : ''}: nothing comes back',
          () async {
        final int all = await stepsOfLook(0);
        for (int n = 0; n <= all; n++) {
          messyPhone();
          startProcess(wait: wait);
          final Future<void> finished = StoreMigration.instance.finished;
          await run(finished, steps: n);
          await TokenStorage.clear(reason: 'logout');
          await finished;
          await StoreMigration.instance.finished;
          await expectNoTrace('signed out at step $n');
        }
      }, timeout: const Timeout(Duration(minutes: 5)));
    }

    test('a whole sign-out between any two steps of another isolate that moves things: nothing comes back', () async {
      final Zone app = Zone.current;
      Future<void> move(String process, Future<void> Function() beforeAnswer) async {
        // Unlike real isolates the two share the preferences object and the event log here: the one must be there
        // before, the other written when this returns.
        await SharedPreferences.getInstance();
        await runZoned(() => StoreMigration(process: process).finished,
            zoneValues: <Object, Object>{#engine: FakeAndroidSecureStorage(phone), #beforeAnswer: beforeAnswer})
            .timeout(const Duration(seconds: 20));
        await StorageEventLog.instance.events();
      }

      int all = 0;
      messyPhone();
      await move(startProcess(), () async => all++);
      expect(all, greaterThan(40));
      for (int n = 1; n <= all; n++) {
        messyPhone();
        int answers = 0;
        // The app does not get to wait for the other isolate, which stands still.
        await move(startProcess(wait: const Duration(microseconds: 1)), () async {
          if (++answers == n) await app.run(() => TokenStorage.clear(reason: 'logout'));
        });
        await StoreMigration.instance.finished;
        await expectNoTrace('signed out before answer $n of $all');
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('killed after any step of a sign-out: what is left never brings the session back', () async {
      TokenStorage.storeTimeout = const Duration(minutes: 5);
      messyPhone();
      startProcess();
      await StoreMigration.instance.finished;
      final int before = phone.steps;
      await TokenStorage.clear(reason: 'logout');
      final int all = phone.steps;
      for (int n = before + 4; n <= all; n++) {
        for (final (int losing, int queued, Set<String> unwritten) in losses) {
          messyPhone();
          startProcess();
          await StoreMigration.instance.finished;
          phone.killAfter = n;
          await run(TokenStorage.clear(reason: 'logout'));
          final String reason = 'killed after step $n of $all, $losing of $queued writes lost, none in $unwritten';
          startProcess(losing: losing, queued: queued, unwritten: unwritten);
          final SharedPreferences prefs = await SharedPreferences.getInstance();
          final bool plainGone = prefs.getString('wb_session_refresh') == null;
          await StoreMigration.instance.finished;
          await prefs.reload();
          expect(prefs.getString('wb_session_refresh') == null, plainGone, reason: '$reason: nothing was put back');
          if (await TokenStorage.readRefreshToken() == null) {
            expect(await TokenStorage.readCredentials(), isNull, reason: '$reason: it would sign the person in again');
          }
          if (plainGone) {
            expect(await TokenStorage.readDeviceId(), isNull, reason: '$reason: the start after it ends the sign-out');
            expect(await BackgroundCredentialStore.readDeviceId(), isNull, reason: reason);
            expect(await BackgroundCredentialStore.readIngestKey(), isNull, reason: reason);
          }
          // What the old files had is dead from the first moment of the sign-out.
          await untilOver((_) async {}, reason: reason);
        }
      }
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

  group('v0.26.51 comes back for a while (a release that was withdrawn)', () {
    final String access = jwt(9, 'a'), refresh = jwt(9, 'r');

    /// The older version after [starts] of this one, at any point of the move or after it. It does not know the new files.
    Future<void> goBack(int starts) async {
      newPhone();
      startProcess();
      await ReleasedStores.save(access, refresh);
      await ReleasedStores.saveLogin('a@b.test', 'secret');
      await ReleasedStores.saveDevice(phoneId, 'key-1');
      for (int i = 0; i < starts; i++) {
        startProcess();
        expect((await TokenStorage.readCredentials())?.password, 'secret');
        expect(await TokenStorage.readDeviceId(), phoneId);
        await TokenStorage.saveTokens(access: access, refresh: refresh);
        await StoreMigration.instance.finished;
      }
      startProcess();
    }

    test('a sign-out there holds: neither the session nor the saved login comes back with the next update', () async {
      for (int starts = 1; starts <= 4; starts++) {
        await goBack(starts);
        await ReleasedStores.signOut();
        await untilOver((String reason) async {
          expect(await TokenStorage.readCredentials(), isNull, reason: '$reason: it would sign the person in again');
          expect(await TokenStorage.hasStoredSession(), isFalse, reason: reason);
          expect(await TokenStorage.readDeviceId(), isNull, reason: reason);
        }, reason: 'after $starts starts');
        for (final String gone in <String>[access, refresh, 'secret', 'a@b.test', phoneId]) {
          expect(phone.dump().values, isNot(contains(gone)), reason: 'after $starts starts');
        }
      }
    });

    test('... and also with the start that gives the move up', () async {
      await goBack(1);
      await ReleasedStores.signOut();
      await (await SharedPreferences.getInstance()).setInt('wb_stores_tries', StoreMigration.maxTries);
      startProcess();
      expect(await TokenStorage.readCredentials(), isNull);
      expect(await TokenStorage.hasStoredSession(), isFalse);
      expect(await state(), 'done');
    });

    test('a session that only ran out there: the phone keeps its id and goes on reporting', () async {
      for (int starts = 1; starts <= 4; starts++) {
        await goBack(starts);
        await ReleasedStores.signOut();
        await ReleasedStores.saveDevice(phoneId, 'key-1');
        keep(phone, 'flutter.wb_bg_kept_for_user', 'user-1');
        await untilOver((String reason) async {
          expect(await TokenStorage.hasStoredSession(), isFalse, reason: reason);
          expect(await TokenStorage.readCredentials(), isNull, reason: reason);
          expect(await TokenStorage.readDeviceId(), phoneId, reason: reason);
          expect(await BackgroundCredentialStore.readIngestKey(), 'key-1', reason: reason);
        }, reason: 'after $starts starts');
      }
    });

    test('still signed in there: the newest session counts, and the rest is where it was', () async {
      for (int starts = 1; starts <= 4; starts++) {
        await goBack(starts);
        final String later = jwt(1, 'later');
        await ReleasedStores.save(jwt(1, 'later a'), later);
        for (int i = 0; i < 4; i++) {
          startProcess();
          expect(await TokenStorage.readRefreshToken(), later);
          expect((await TokenStorage.readCredentials())?.password, 'secret');
          expect(await TokenStorage.readDeviceId(), phoneId);
          await StoreMigration.instance.finished;
        }
      }
    });
  });

  group('a phone whose storage is in trouble', () {
    test('the encrypted form cannot be opened for a while: nothing is lost, the next good start moves it', () async {
      messyPhone();
      final Map<String, String> before = phone.dump();
      phone.brokenKeysets.addAll(<String>[...prefixOf.keys, 'openfamily_session_a']);
      startProcess();
      expect(await TokenStorage.readRefreshToken(), isNotNull, reason: 'the plain copy still signs in');
      await StoreMigration.instance.finished;
      before.forEach((String k, String v) {
        if (k.contains('[encrypted]')) expect(phone.dump()[k], v, reason: k);
      });
      phone.brokenKeysets.clear();
      await untilOver(expectAllHome);
    });

    /// [trouble]: at the first start after that no encrypted form can be opened either.
    Future<void> losePreferences({required bool trouble}) async {
      for (int starts = 1; starts <= 5; starts++) {
        newPhone();
        startProcess();
        await ReleasedStores.save(jwt(9, 'a'), jwt(9, 'r'));
        await ReleasedStores.saveLogin('a@b.test', 'secret');
        await ReleasedStores.saveDevice(phoneId, 'key-1');
        final String later = jwt(1, 'later');
        for (int i = 0; i < starts; i++) {
          startProcess();
          await TokenStorage.saveTokens(access: jwt(1, 'later a'), refresh: later);
          await StoreMigration.instance.finished;
        }
        // The file is damaged: Android goes on with an empty one.
        SharedPreferencesStorePlatform.instance = FakePhonePrefs(phone);
        if (trouble) phone.brokenKeysets.addAll(<String>[...prefixOf.keys, 'openfamily_session_a']);
        for (int i = 1; i <= 4; i++) {
          startProcess();
          final String reason = 'lost after $starts starts, start $i since';
          expect(await TokenStorage.readRefreshToken(), later, reason: reason);
          expect((await TokenStorage.readCredentials())?.password, 'secret', reason: reason);
          if (phone.brokenKeysets.isEmpty) expect(await TokenStorage.readDeviceId(), phoneId, reason: reason);
          await StoreMigration.instance.finished;
          phone.brokenKeysets.clear();
        }
      }
    }

    test('the plain preferences are lost: the other copies keep the session, the saved login and the id',
        () => losePreferences(trouble: false));

    test('... and the encrypted files do not open for a while: the last copy keeps them', () => losePreferences(trouble: true));

    test('without a plain copy the session waits for the good start too', () async {
      old(oldB, 'session_b_refresh', newest, plain: true);
      old(bgFile, 'ingest_key', 'key-1');
      phone.brokenKeysets.add(bgFile);
      startProcess();
      await StoreMigration.instance.finished;
      expect(phone.dump().values, contains(newest), reason: 'the proof of a session could not be read');
      phone.brokenKeysets.clear();
      await untilOver((String reason) async => expect(await TokenStorage.readRefreshToken(), newest, reason: reason));
    });

    test('the other isolate gets in between the check for that: what this one cannot see is still not gone', () async {
      newPhone(<String, Object>{'wb_stores_tries': 1}); // the second try starts with the file that does not open
      old(oldB, 'session_b_refresh', newest, plain: true);
      old(bgFile, 'ingest_key', 'key-1');
      phone.brokenKeysets.add(bgFile);
      final FakeAndroidSecureStorage other = FakeAndroidSecureStorage(phone);
      startProcess();
      final Zone app = Zone.current;
      await runZoned(() => StoreMigration.instance.finished, zoneValues: <Object, Object>{
        #beforeAnswer: () async {
          if (engine.calls.lastOrNull != 'write openfamily_session_a probe') return;
          await app.run(() => runZoned(() => TokenStorage.storeA.read(key: 'x'), zoneValues: <Object, Object>{#engine: other}));
        },
      });
      expect(other.calls, <String>['read openfamily_session_a x']);
      expect(phone.dump().values, contains(newest));
      phone.brokenKeysets.clear();
      await untilOver((String reason) async => expect(await TokenStorage.readRefreshToken(), newest, reason: reason));
    });

    test('signed out while the encrypted form did not open: the isolate that sees the rest at the next start deletes it', () async {
      for (int starts = 1; starts <= 3; starts++) {
        newPhone();
        startProcess();
        await ReleasedStores.save(jwt(9, 'a'), jwt(9, 'r'));
        await ReleasedStores.vault.write(key: 'identity_seed', value: blob('seed'));
        for (int i = 1; i <= starts; i++) {
          startProcess();
          await TokenStorage.saveTokens(access: jwt(5, 'a2'), refresh: jwt(5, 'r2'));
          await TokenStorage.saveDeviceId(phoneId);
          await StoreMigration.instance.finished;
        }
        phone.brokenKeysets.add(vaultFile);
        startProcess();
        await SecureVault().names();
        await TokenStorage.clear(reason: 'logout');
        await StoreMigration.instance.finished;
        expect(phone.dump().keys, contains('openfamily_session_a[encrypted] sa__refresh_token_v2'), reason: 'out of its sight');

        // The background isolate comes first, and has the same trouble.
        final String name = startProcess();
        final FakeAndroidSecureStorage other = FakeAndroidSecureStorage(phone);
        await runZoned(() async {
          await SecureVault().names();
          await StoreMigration(process: name).finished;
        }, zoneValues: <Object, Object>{#engine: other});
        expect(await TokenStorage.readDeviceId(), isNull, reason: 'after $starts starts');
        expect(await TokenStorage.hasStoredSession(), isFalse, reason: 'after $starts starts');
        await StoreMigration.instance.finished;
        expect(phone.dump().keys.where((String k) => k.startsWith('openfamily_session_a[')), isEmpty, reason: 'after $starts starts');
        phone.brokenKeysets.clear();
      }
    });

    test('one file never opens again: the others are brought home all the same, and it ends', () async {
      messyPhone();
      phone.brokenKeysets.add(oldB);
      for (int i = 0; i <= StoreMigration.maxTries && await state() != 'done'; i++) {
        startProcess();
        await StoreMigration.instance.finished;
      }
      expect(await state(), 'done');
      startProcess();
      expect((await TokenStorage.readCredentials())?.password, 'secret');
      expect(await TokenStorage.readDeviceId(), phoneId);
      expect(await TokenStorage.readRefreshToken(), isNotNull);
      expect(engine.used, isNot(contains(oldB)));
      expect(utf8.decode((await SecureVault().read('identity_seed'))!), '12345678901234567890123456789012');
    });

    test('a full disk: the background isolate still finds its credentials, and the move starts when there is room', () async {
      messyPhone();
      old(bgFile, 'device_id', phoneId);
      phone.full = true;
      startProcess();
      // The new files cannot be made now. One that fails would hide every other store until the process ends.
      expect(await BackgroundCredentialStore.readDeviceId(), phoneId);
      await StoreMigration.instance.finished;
      expect(await BackgroundCredentialStore.readIngestKey(), 'key-1');
      phone.full = false;
      await untilOver(expectAllHome);
    });

    test('signed in again while only the small files had room: they keep the session', () async {
      for (final bool ranOut in <bool>[false, true]) {
        for (int starts = 0; starts <= 5; starts++) {
          newPhone();
          startProcess();
          await ReleasedStores.save(jwt(9, 'a'), jwt(9, 'r'));
          await ReleasedStores.saveLogin('a@b.test', 'old secret');
          await ReleasedStores.saveDevice(phoneId, 'key-1');
          for (int i = 0; i < starts; i++) {
            startProcess();
            await StoreMigration.instance.finished;
          }
          startProcess();
          await TokenStorage.clear(reason: 'over', keepOfflineData: ranOut);
          await StoreMigration.instance.finished;
          // So long ago that the diary no longer says when.
          for (int i = 0; starts == 5 && i < SessionDiary.maxEvents; i++) {
            SessionDiary.instance.record('gate', 'none');
          }
          await SessionDiary.instance.events();
          startProcess();
          phone.almostFull = true;
          final String later = jwt(-1, 'later');
          await TokenStorage.saveTokens(access: jwt(-1, 'later a'), refresh: later);
          await TokenStorage.saveCredentials(email: 'a@b.test', password: 'secret');
          await TokenStorage.saveDeviceId(phoneId);
          for (int i = 1; i <= 4; i++) {
            startProcess();
            final String reason = '${ranOut ? 'ran out' : 'signed out'} after $starts starts, start $i since';
            expect(await TokenStorage.readRefreshToken(), later, reason: reason);
            expect((await TokenStorage.readCredentials())?.password, 'secret', reason: reason);
            expect(await TokenStorage.readDeviceId(), phoneId, reason: reason);
            await StoreMigration.instance.finished;
            if (i == 2) phone.almostFull = false;
          }
        }
      }
    });

    test('a file that hangs: the app starts with the plain copy, and after a few starts nobody asks it again', () async {
      messyPhone();
      phone.stuck.add(oldB);
      TokenStorage.storeTimeout = const Duration(milliseconds: 20);
      for (int i = 0; i <= StoreMigration.maxTries && await state() != 'done'; i++) {
        startProcess(limit: const Duration(milliseconds: 20));
        expect(await TokenStorage.readRefreshToken().timeout(const Duration(seconds: 5)), isNotNull);
        await StoreMigration.instance.finished;
      }
      expect(await state(), 'done');
      startProcess();
      expect(await TokenStorage.readRefreshToken(), isNotNull);
      await TokenStorage.saveDeviceId(phoneId);
      expect(await TokenStorage.readDeviceId(), phoneId, reason: 'the stores answer again');
      expect(engine.used, isNot(contains(oldB)));
    });

    test('a file that keeps what it should delete is given up on, and a sign-out still holds', () async {
      messyPhone();
      phone.ignoresDeletes.addAll(<String>[oldB, oldC]);
      for (int i = 0; i < 3; i++) {
        startProcess();
        await expectAllHome('start $i');
        await StoreMigration.instance.finished;
      }
      await TokenStorage.clear(reason: 'logout');
      await StoreMigration.instance.finished;
      for (int i = 0; i <= StoreMigration.maxTries && await state() != 'done'; i++) {
        startProcess();
        expect(await TokenStorage.hasStoredSession(), isFalse);
        expect(await TokenStorage.readCredentials(), isNull);
        await StoreMigration.instance.finished;
      }
      expect(await state(), 'done');
      startProcess();
      expect(await TokenStorage.hasStoredSession(), isFalse);
      expect(await TokenStorage.readCredentials(), isNull);
      expect(engine.used.intersection(oldFiles), isEmpty);
    });
  });

  group('a sign-out that was cut short, and a store that hangs', () {
    tearDown(() => TokenStorage.storeTimeout = const Duration(seconds: 5));

    test('a phone clock behind the server: what the sign-out marked dead does not count as a later session', () async {
      // Issued ten minutes "after" the sign-out below, going by the phone's clock.
      final String access = jwt(-10, 'a'), refresh = jwt(-10, 'r');
      newPhone();
      startProcess();
      await TokenStorage.saveTokens(access: access, refresh: refresh);
      await TokenStorage.saveCredentials(email: 'a@b.test', password: 'secret');
      await StoreMigration.instance.finished;
      // Android ended the app during "Log out": it is written down and the plain copy is gone, the rest is not.
      SessionDiary.instance.record('clear', 'reason=logout');
      await TokenStorage.markSpent(refresh);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove('wb_session_access');
      await prefs.remove('wb_session_refresh');
      await pumpEventQueue();

      startProcess();
      await StoreMigration.instance.finished;
      expect(await TokenStorage.readCredentials(), isNull);
      for (final String gone in <String>['secret', access, refresh]) {
        expect(phone.dump().values, isNot(contains(gone)));
      }
    });

    test('a store that never answers does not stop the sign-out, which says that it failed', () async {
      newPhone();
      startProcess();
      await TokenStorage.saveTokens(access: jwt(1, 'a'), refresh: jwt(1, 'r'));
      await TokenStorage.saveCredentials(email: 'a@b.test', password: 'secret');
      await StoreMigration.instance.finished;
      TokenStorage.storeTimeout = const Duration(milliseconds: 20);
      phone.stuck.add(TokenStorage.storeC.aOptions.sharedPreferencesName!);

      await expectLater(
          TokenStorage.clear(reason: 'logout').timeout(const Duration(seconds: 10), onTimeout: () => fail('it hangs')),
          throwsStateError);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString('wb_session_refresh'), isNull);
    });
  });
}

/// Adds one plain preference to the phone's current ones.
void keep(FakePhone phone, String key, Object value) {
  unawaited(SharedPreferencesStorePlatform.instance.setValue(value is String ? 'String' : 'StringList', key, value));
}
