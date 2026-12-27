import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pinned_secure_storage.dart';
import 'refresh_lease.dart';
import 'session_diary.dart';
import 'session_gate.dart';
import 'storage_event_log.dart';
import 'token_storage.dart';

/// What the token stores keep.
enum StoreItem { session, login, device }

/// Android, once per install: brings what v0.26.51 and older left in the wrong file to where [TokenStorage] reads it.
///
/// One of the stores had no file name of its own then, so its entries (the session, the device id) went into
/// whichever file the plugin had used last, some into several, and its calls moved the second copy of the session
/// and the saved login to where their own store no longer saw them (see [PinnedSecureStorage]). The end-to-end keys
/// were never in the way; only the note `device_id` next to them can have been written over, and `SecureVault` still
/// has that one in its mirror. The token stores have new files now, so an old one is never in use while this looks at
/// it.
///
/// The newest copy wins, and after a sign-out nothing comes back. An old copy goes only when a process finds the new
/// one in place as it starts: the plugin's writes reach the disk a moment after it answers, and Android may write a
/// later change of one file before an earlier one of another. So this takes three starts (copy, delete, nothing left
/// to do), and a process that is killed on the way only makes the next one look again.
class StoreMigration {
  StoreMigration({String? process, this.callLimit = const Duration(seconds: 5), this.maxWait = const Duration(seconds: 5)})
      : _name = process;

  /// The one of this isolate. The UI and the background isolates share a process and take turns.
  static StoreMigration instance = StoreMigration();

  /// Every file the store without a name can have written to: its own, and those it shared an engine with.
  static const _Place _unnamed = _Place('FlutterSecureStorage', 'VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg');
  static const _Place _sessionB = _Place('openfamily_session_b', 'sb_');
  static const _Place _savedLogin = _Place('openfamily_saved_login', 'sl_');
  static const _Place _background = _Place('openfamily_bg_credentials', 'bg_');
  static const _Place _vault = _Place('openfamily_e2ee', 'e2ee_');
  static const _Place _backup = _Place('of_session_backup', 'of_b_'); // v0.8.5 only
  static const List<_Place> _places = <_Place>[_unnamed, _sessionB, _savedLogin, _background, _vault, _backup];

  static const List<String> _refreshKeys = <String>['refresh_token_v2', 'refresh_token', 'session_b_refresh', 'b_refresh_token'];
  static const List<String> _accessKeys = <String>['access_token_v2', 'access_token', 'session_b_access', 'b_access_token'];
  static const String _emailKey = 'saved_login_email', _passwordKey = 'saved_login_password';
  static const String _deviceKey = 'device_id', _photoKey = 'profile_photo_path', _ingestKey = 'ingest_key';

  /// Plain preferences (on the disk when the call returns). [_stateKey]: the last process that looked, then [_done].
  static const String _stateKey = 'wb_stores_moved', _done = 'done';
  static const String _triesKey = 'wb_stores_tries', _settledKey = 'wb_stores_settled_';

  /// How many looks in a row may fail or not come to an end. A store that never answers, or keeps what it was told to
  /// delete, must not cost time at every start for ever. Nothing reads the old files after that.
  static const int maxTries = 5;

  /// How long one call may take before the store counts as stuck, and how long the app waits for its values.
  final Duration callLimit, maxWait;

  final String? _name;
  String get _process => _name ?? _thisProcess;

  /// The number of this process and when it began: numbers come round again after a restart of the phone.
  static final String _thisProcess = () {
    try {
      return '$pid.${File('/proc/self/stat').readAsStringSync().split(') ').last.split(' ')[19]}';
    } catch (_) {
      return '$pid';
    }
  }();

  /// Whether that preferences file is on this phone (opening an encrypted one that is not would create it).
  static bool Function(String file) exists = _onDisk;
  static bool _onDisk(String file) {
    final Directory dir = Directory('${Directory.systemTemp.parent.path}/shared_prefs');
    if (!dir.existsSync()) return true; // not where Android keeps them today: ask the plugin
    return File('${dir.path}/$file.xml').existsSync() || File('${dir.path}/$file.xml.bak').existsSync();
  }

  Future<void>? _ready;
  Future<void> _running = Future<void>.value();

  /// What the app has written or removed itself since ([settle]), and whose old copies it wanted gone at once.
  final Set<StoreItem> _settled = <StoreItem>{}, _removed = <StoreItem>{};
  bool _changed = false, _failed = false;

  static void _log(String detail) => StorageEventLog.instance.record('stores_moved', store: 'tokens', detail: detail);

  /// Completes when the values are where they belong, after [maxWait] at the latest. Never throws. Whoever reads
  /// or writes the token stores waits for it first.
  Future<void> ready() async {
    if (!PinnedSecureStorage.onAndroid()) return;
    await (_ready ??= _start());
  }

  /// Completes when the old copies that can go are gone too, which nobody waits for.
  @visibleForTesting
  Future<void> get finished async {
    await ready();
    await _running;
  }

  /// To be called before the app itself writes or removes these. What an old file holds of them is out of date from
  /// now on, at later starts and in the other isolates too. Completes when nothing here writes them any more.
  ///
  /// [removing]: they are meant to be gone, so their old copies go now and not at the next start.
  Future<void> settle(Set<StoreItem> items, {bool removing = false}) async {
    _settled.addAll(items);
    if (!PinnedSecureStorage.onAndroid()) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_stateKey) != _done) {
        for (final StoreItem i in items) {
          await prefs.setBool('$_settledKey${i.name}', true);
        }
      }
    } catch (_) {}
    if (removing && !_removed.containsAll(items)) {
      _removed.addAll(items);
      _ready = _start(again: true);
    }
    await ready();
  }

  Future<void> _start({bool again = false}) async {
    final Completer<void> home = Completer<void>();
    _running = _running.then((_) => _run(home, again: again)).whenComplete(() {
      if (!home.isCompleted) home.complete();
    });
    await home.future.timeout(maxWait, onTimeout: () => _log('late'));
  }

  /// One look per process, whichever isolate comes first; [again]: one more, to remove what [_settled] names.
  Future<void> _run(Completer<void> home, {required bool again}) async {
    RefreshLease? lease;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_stateKey) == _done && (again || _signedIn(prefs))) return;
      // Named after the process: one that was killed must not keep the next one waiting.
      lease = await RefreshLease.acquire(name: 'orbitly_stores_$_process.lease');
      await prefs.reload();
      final String? state = prefs.getString(_stateKey);
      final bool first = state != _process;
      if (state != _done && (first || again)) await _look(prefs, home, first: first);
      // The other isolate may have looked, and not seen everything.
      if (!again && !home.isCompleted) await _forget(prefs);
    } catch (e) {
      _log('stopped ${e.runtimeType}');
    } finally {
      await lease?.release();
    }
  }

  /// When the session is over, the new files must not say otherwise. They do if v0.26.51 or older came back for a while
  /// (a release that was withdrawn) and the person signed out there: it does not know them, and the saved login in them
  /// would sign the account in again. A sign-out that Android cut short leaves something too: this ends it.
  ///
  /// That there is no plain copy of the session proves nothing: the others are there for the day that file is lost, and
  /// the diary with it. So only a sign-out that was written down counts, and only against what is older than it. (That
  /// file is much bigger than the others: with little room left on the disk a later session may be in them alone.)
  Future<void> _forget(SharedPreferences prefs) async {
    if (_signedIn(prefs)) return;
    final DateTime? over = await _signedOut();
    if (over == null) return;
    final bool ranOut = prefs.getString(TokenStorage.keptForUserKey) != null; // then the phone goes on reporting
    final Map<FlutterSecureStorage, Map<String, String>> held = <FlutterSecureStorage, Map<String, String>>{};
    for (final FlutterSecureStorage s in <FlutterSecureStorage>[
      TokenStorage.storeA,
      TokenStorage.storeB,
      TokenStorage.storeC,
      if (!ranOut) _open(_background),
    ]) {
      if (!exists(s.aOptions.sharedPreferencesName!)) continue;
      await _step(() async {
        held[s] = await _call(s.readAll());
        return true;
      });
    }
    for (final Map<String, String> values in held.values) {
      for (final String k in _refreshKeys) {
        final String token = values[k] ?? '';
        if (!(jwtIssuedAtOf(token)?.isAfter(over) ?? false)) continue;
        // Newer than the sign-out: a later session. Unless the sign-out marked it dead: then it is one of its own
        // leftovers, which a phone clock behind the server's makes look newer.
        if (!await TokenStorage.isSpent(token)) return;
      }
    }
    for (final MapEntry<FlutterSecureStorage, Map<String, String>> e in held.entries) {
      for (final String key in e.value.keys) {
        await prefs.reload();
        if (_signedIn(prefs)) return;
        if (key == _deviceKey && ranOut) continue;
        await _step(() async {
          await _call(e.key.delete(key: key));
          return true;
        });
      }
    }
  }

  /// Reads the old files, brings home what is missing there ([home]), and deletes what is no longer needed.
  Future<void> _look(SharedPreferences prefs, Completer<void> home, {required bool first}) async {
    final List<_Place> there = <_Place>[
      for (final _Place p in _places)
        if (exists(p.file)) p,
    ];
    final int tries = prefs.getInt(_triesKey) ?? 0;
    if (first) {
      if (there.isEmpty || tries >= maxTries) {
        if (there.isNotEmpty) _log('gave up');
        return _end(prefs);
      }
      await prefs.setInt(_triesKey, tries + 1);
      // No room on the disk: a new encrypted file that cannot be made would hide all the others ([_encryptionHeld]).
      if (!await prefs.setString(_stateKey, _process)) return _log('no room');
    }
    _settled.addAll(StoreItem.values.where((StoreItem i) => prefs.getBool('$_settledKey${i.name}') ?? false));
    _changed = _failed = false;

    // One damaged file makes every file after it look empty until the process ends ([_encryptionHeld]), so each
    // try starts with another one.
    final _Found found = _Found();
    for (int i = 0; i < there.length; i++) {
      final _Place p = there[(i + tries) % there.length];
      found[p] = await _entries(p);
    }
    final bool sawAll = await _step(_encryptionHeld) && !_failed;

    // Whose old copies can go. Only the first look of a process can tell that a new one is on the disk.
    final Set<StoreItem> spare = <StoreItem>{
      if (first) ...<StoreItem>{
        if (await _step(() => _bringSession(prefs, found, sawAll: sawAll))) StoreItem.session,
        if (await _step(() => _bringDevice(prefs, found, sawAll: sawAll))) StoreItem.device,
        if (await _step(() => _bringLogin(prefs, found, sawAll: sawAll))) StoreItem.login,
      },
    };
    if (first) await _forget(prefs);
    home.complete();

    int removed = 0;
    for (final MapEntry<_Place, Map<String, String>> e in found.entries) {
      for (final String key in e.value.keys) {
        final StoreItem? item = switch (key) {
          _photoKey => null, // only a path, and nothing reads it any more
          _deviceKey => StoreItem.device,
          _emailKey || _passwordKey => StoreItem.login,
          _ => StoreItem.session,
        };
        // The background store keeps these two itself, under the same names.
        if (e.key == _background && (key == _deviceKey || key == _ingestKey)) continue;
        if (item != null && !spare.contains(item) && !_settled.contains(item)) continue;
        await _step(() async {
          final FlutterSecureStorage s = _open(e.key);
          // The vault has a note of its own under this name, which never looks like an id of the server.
          if (e.key == _vault && key == _deviceKey && !isServerDeviceId(await _call(s.read(key: key)))) return true;
          await _drop(s, key);
          if (await _call(s.read(key: key)) != null) _failed = true;
          removed++;
          return true;
        });
      }
    }

    final bool whole = sawAll && !_failed;
    _log('${first ? 'try=${tries + 1}' : 'again'} removed=$removed changed=$_changed${whole ? '' : ' incomplete'}');
    if (!first || !whole) return;
    // Only a look that finds everything in place, on the disk, ends this for good.
    if (!_changed) return _end(prefs);
    await prefs.remove(_triesKey);
  }

  Future<void> _end(SharedPreferences prefs) async {
    await prefs.setString(_stateKey, _done);
    await prefs.remove(_triesKey);
    for (final StoreItem i in StoreItem.values) {
      await prefs.remove('$_settledKey${i.name}');
    }
  }

  // ---- the old files ---------------------------------------------------------

  FlutterSecureStorage _open(_Place p) => PinnedSecureStorage(
        aOptions: AndroidOptions(
            encryptedSharedPreferences: true, resetOnError: false, sharedPreferencesName: p.file, preferencesKeyPrefix: p.prefix),
      );

  /// The entries of [p] that matter here. Those the plugin's own cipher wrote come along: the call moves them over
  /// an older encrypted copy, as the calls of the store without a name did.
  Future<Map<String, String>> _entries(_Place p) async {
    final FlutterSecureStorage s = _open(p);
    const List<String> byUnnamed = <String>['refresh_token_v2', 'refresh_token', 'access_token_v2', 'access_token', _deviceKey, _photoKey];
    const List<String> any = <String>[..._refreshKeys, ..._accessKeys, _emailKey, _passwordKey, _deviceKey, _photoKey, _ingestKey];
    // The vault holds the offline copies too: ask it for what can be there, not for everything.
    if (p != _vault) {
      try {
        final Map<String, String> all = await _call(s.readAll());
        return <String, String>{
          for (final String k in any)
            if (all[k] != null) k: all[k]!,
        };
      } on PlatformException {
        _failed = true; // one entry that does not open hides the others: ask for each
      }
    }
    final Map<String, String> out = <String, String>{};
    for (final String k in p == _vault ? byUnnamed : any) {
      try {
        final String? v = await _call(s.read(key: k));
        if (v != null) out[k] = v;
      } on PlatformException {
        _failed = true;
      }
    }
    return out;
  }

  /// When EncryptedSharedPreferences cannot be opened, the plugin says nothing and uses the plain form of every file
  /// until the process ends: what is encrypted then looks missing. An entry that a call without encryption can see
  /// gives that away.
  Future<bool> _encryptionHeld() async {
    const String probe = 'probe';
    const FlutterSecureStorage s = TokenStorage.storeA;
    final FlutterSecureStorage plain = PinnedSecureStorage(
      aOptions: AndroidOptions(
          resetOnError: false,
          sharedPreferencesName: s.aOptions.sharedPreferencesName,
          preferencesKeyPrefix: s.aOptions.preferencesKeyPrefix),
    );
    await _call(s.write(key: probe, value: '1'));
    // Seen here and not there. In neither: another isolate, which can open the file, has just moved it.
    final bool held = await _call(plain.read(key: probe)) == null && await _call(s.read(key: probe)) != null;
    await _call(s.delete(key: probe));
    return held;
  }

  // ---- bringing the values home: each returns whether the old copies can go ----

  /// The session. Every version since v0.9.2 writes the plain copy first, so an old file matters only when it holds
  /// a newer token, or when there is no plain copy although nobody signed out.
  Future<bool> _bringSession(SharedPreferences prefs, _Found found, {required bool sawAll}) async {
    if (_settled.contains(StoreItem.session)) return true;
    final String held = prefs.getString(TokenStorage.prefRefreshKey) ?? '';
    DateTime? newest;
    if (held.isNotEmpty) {
      newest = jwtIssuedAtOf(held);
      if (newest == null) return true; // nothing to compare with: what the app uses stays
    } else if (!await _stillSignedIn(prefs, found)) {
      return sawAll; // the proof of a session may be in what could not be read
    }
    String refresh = '';
    for (final String t in found.all(_refreshKeys)) {
      final DateTime? at = jwtIssuedAtOf(t), until = jwtExpiryOf(t);
      if (at == null || (newest != null && !at.isAfter(newest))) continue;
      if (held.isNotEmpty && jwtUserIdOf(t) != jwtUserIdOf(held)) continue; // of another account, maybe another server
      if ((until != null && until.isBefore(DateTime.now())) || await TokenStorage.isSpent(t)) continue;
      refresh = t;
      newest = at;
    }
    if (refresh.isEmpty) return true;
    // The access token that goes with it, if one is left: the writes of one sign-in were spread over the files.
    String access = '';
    for (final String t in found.all(_accessKeys)) {
      final DateTime? at = jwtIssuedAtOf(t), best = jwtIssuedAtOf(access);
      if (at != null && jwtUserIdOf(t) == jwtUserIdOf(refresh) && (best == null || at.isAfter(best))) access = t;
    }
    String now() => prefs.getString(TokenStorage.prefRefreshKey) ?? '';
    if (await _settledElsewhere(prefs, StoreItem.session) || _settled.contains(StoreItem.session) || now() != held) return false;
    _changed = true;
    // Both at once: a pair that the app saves in the meantime is written after them.
    final List<bool> ok = await Future.wait(<Future<bool>>[
      prefs.setString(TokenStorage.prefAccessKey, access),
      prefs.setString(TokenStorage.prefRefreshKey, refresh),
    ]);
    if (ok.contains(false)) _failed = true;
    if (await _settledElsewhere(prefs, StoreItem.session) && now() == refresh) {
      await prefs.remove(TokenStorage.prefAccessKey);
      await prefs.remove(TokenStorage.prefRefreshKey);
    }
    return false;
  }

  /// There is no plain copy of the session: did it get lost, or did the session end? In every version a sign-out
  /// removed the key for background reports, and since v0.9.0 it left a line in the diary.
  Future<bool> _stillSignedIn(SharedPreferences prefs, _Found found) async {
    if (prefs.getString(TokenStorage.keptForUserKey) != null) return false;
    if ((found[_background]?[_ingestKey] ?? '').isEmpty) return false;
    return await _signedOut() == null;
  }

  /// When the last sign-out was, going by the diary. Null: none is noted, or a session was saved after it.
  Future<DateTime?> _signedOut() async {
    for (final String e in (await SessionDiary.instance.events()).reversed) {
      final List<String> words = e.split(' ');
      if (words.length < 2 || words[1] != 'clear' && words[1] != 'save') continue;
      return words[1] == 'clear' ? DateTime.tryParse(words.first) : null;
    }
    return null;
  }

  /// This phone's id on the server. The background store always had a file of its own and got every new id last.
  Future<bool> _bringDevice(SharedPreferences prefs, _Found found, {required bool sawAll}) async {
    if (_settled.contains(StoreItem.device)) return true;
    final Map<String, String> bg = found[_background] ?? const <String, String>{};
    final String? noted = bg[_deviceKey];
    final bool reports = (bg[_ingestKey] ?? '').isNotEmpty;
    String? id;
    bool spare = sawAll;
    // A session that only ran out keeps the phone reporting under its id.
    if (_signedIn(prefs) || prefs.getString(TokenStorage.keptForUserKey) != null) {
      id = await _call(TokenStorage.storeA.read(key: TokenStorage.deviceIdKey));
      spare = true;
      if (id == null) {
        final Set<String> strays = <String>{
          for (final _Place p in found.keys)
            if (p != _background && isServerDeviceId(found[p]![_deviceKey])) found[p]![_deviceKey]!,
        };
        // Two different ones: neither. Registering again gives this install the id it has on the server.
        id = isServerDeviceId(noted) ? noted : (strays.length == 1 ? strays.single : null);
        if (id != null) {
          await _put(prefs, StoreItem.device, TokenStorage.storeA, TokenStorage.deviceIdKey, id);
          spare = false;
        }
      }
    }
    if (isServerDeviceId(noted) || (noted == null && !reports) || _settled.contains(StoreItem.device)) return spare;
    // Background reports are signed with this id, and it is missing, or the vault's note was copied over it.
    final FlutterSecureStorage s = _open(_background);
    if (id != null) {
      await _put(prefs, StoreItem.device, s, _deviceKey, id);
      return spare;
    }
    if (noted != null) await _drop(s, _deviceKey);
    // The key is no use without its id: the open app then asks for both again (DeviceService.ensureIngestKey).
    if (reports) await _call(s.write(key: 'ingest_key_doubtful', value: '1'));
    return spare;
  }

  /// The saved login of "Keep me signed in", unless it was meant to be gone.
  Future<bool> _bringLogin(SharedPreferences prefs, _Found found, {required bool sawAll}) async {
    if (_settled.contains(StoreItem.login)) return true;
    final String email = found[_savedLogin]?[_emailKey] ?? '', password = found[_savedLogin]?[_passwordKey] ?? '';
    if (email.isEmpty || password.isEmpty) return !_failed;
    if (!_signedIn(prefs)) return sawAll;
    if (!(prefs.getBool(TokenStorage.keepSignedInPref) ?? true)) return true;
    if (prefs.getBool(TokenStorage.twoFactorLoginPref) ?? false) return true;
    // Switched off lately: that deleted only the copy which its own store could see.
    if ((await SessionDiary.instance.events()).any((String e) => e.endsWith(' keep_signed_in off'))) return true;
    const FlutterSecureStorage s = TokenStorage.storeC;
    if ((await _call(s.read(key: TokenStorage.credPasswordKey)) ?? '').isNotEmpty) return true;
    await _put(prefs, StoreItem.login, s, TokenStorage.credEmailKey, email);
    await _put(prefs, StoreItem.login, s, TokenStorage.credPasswordKey, password);
    return false;
  }

  static bool _signedIn(SharedPreferences prefs) => (prefs.getString(TokenStorage.prefRefreshKey) ?? '').isNotEmpty;

  // ---- single calls ----------------------------------------------------------

  /// A store that hangs keeps every later call waiting too, so that ends the whole look ([TimeoutException]).
  Future<T> _call<T>(Future<T> call) => call.timeout(callLimit);

  /// Writes a copy and reads it back, unless the app writes or removes the item itself.
  Future<void> _put(SharedPreferences prefs, StoreItem item, FlutterSecureStorage s, String key, String value) async {
    if (await _settledElsewhere(prefs, item) || _settled.contains(item)) return;
    _changed = true;
    await _call(s.write(key: key, value: value));
    final bool same = await _call(s.read(key: key)) == value;
    if (!same) _failed = true;
    // The other isolate may have deleted here just before the copy came. (This one waits for [ready] first.)
    if (await _settledElsewhere(prefs, item) && same) await _call(s.delete(key: key));
  }

  Future<void> _drop(FlutterSecureStorage s, String key) {
    _changed = true;
    return _call(s.delete(key: key));
  }

  /// Whether another isolate has called [settle] for this since the look began.
  Future<bool> _settledElsewhere(SharedPreferences prefs, StoreItem item) async {
    await prefs.reload();
    return !_settled.contains(item) && (prefs.getBool('$_settledKey${item.name}') ?? false);
  }

  /// One step. A store that answers with an error leaves this step undone, not the others.
  Future<bool> _step(Future<bool> Function() step) async {
    try {
      return await step();
    } on PlatformException {
      _failed = true;
      return false;
    }
  }
}

/// A preferences file of v0.26.51 and older, and the prefix of its entries.
class _Place {
  const _Place(this.file, this.prefix);
  final String file;
  final String prefix;
}

/// What the old files hold.
class _Found {
  final Map<_Place, Map<String, String>> _in = <_Place, Map<String, String>>{};
  Map<String, String>? operator [](_Place p) => _in[p];
  void operator []=(_Place p, Map<String, String> values) => _in[p] = values;
  Iterable<_Place> get keys => _in.keys;
  Iterable<MapEntry<_Place, Map<String, String>>> get entries => _in.entries;

  /// The values under any of [names], in every file.
  Iterable<String> all(List<String> names) => <String>[
        for (final Map<String, String> values in _in.values)
          for (final String n in names)
            if (values[n] != null) values[n]!,
      ];
}
