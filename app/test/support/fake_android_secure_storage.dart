// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// One preferences file on the phone. EncryptedSharedPreferences and the plugin's own cipher keep their entries in
/// the same XML file, and neither sees the other's.
class FakePrefsFile {
  /// Entries written without `encryptedSharedPreferences`: name in the file -> value.
  final Map<String, String> plain = <String, String>{};

  /// Entries written with it.
  final Map<String, String> encrypted = <String, String>{};

  /// Whether the XML file exists: reading does not create it, opening the encrypted form does (its keysets).
  bool onDisk = false;
}

/// What is on the phone. It outlives the processes of the app, and every engine of the app shares it.
class FakePhone {
  final Map<String, FakePrefsFile> files = <String, FakePrefsFile>{};

  /// Files whose EncryptedSharedPreferences cannot be opened (a lost or damaged keyset).
  final Set<String> brokenKeysets = <String>{};

  /// Files in which any call hangs, and with it the plugin's one worker thread.
  final Set<String> stuck = <String>{};

  /// Files that say yes to a delete and keep the entry.
  final Set<String> ignoresDeletes = <String>{};

  /// No room on the disk: no file can be made, and what is written is gone when the process ends.
  bool full = false;

  /// Hardly any room: the plain preferences, by far the biggest file, cannot be written any more. The others can.
  bool almostFull = false;

  /// Android kills the app after this many storage steps (plugin calls and plain writes); null: never.
  int? killAfter;
  int steps = 0;
  bool get dead => killAfter != null && steps >= killAfter!;

  /// How to undo the plain writes that had no room, oldest first.
  final List<void Function()> _unsaved = <void Function()>[];

  /// The plugin's `apply()` writes of this process, oldest first: which file, and how to undo it.
  final List<(FakePrefsFile, void Function())> _applied = <(FakePrefsFile, void Function())>[];

  /// Takes one step; false when the process is gone by now.
  bool step() {
    if (dead) return false;
    steps++;
    return true;
  }

  FakePrefsFile file(String name) => files.putIfAbsent(name, FakePrefsFile.new);

  void put(FakePrefsFile f, Map<String, String> form, String key, String value) {
    final String? before = form[key];
    form[key] = value;
    f.onDisk = true;
    _applied.add((f, () => before == null ? form.remove(key) : form[key] = before));
  }

  void remove(FakePrefsFile f, Map<String, String> form, String key) {
    final String? before = form.remove(key);
    if (before != null) _applied.add((f, () => form[key] = before));
  }

  /// The process ends while its last [queued] `apply()` writes still wait for the disk, and the last [losing] of them
  /// never have their turn.
  ///
  /// SharedPreferencesImpl.writeToFile writes a file only at the last of its waiting changes and skips the others. So
  /// a file with a change among the lost ones loses every change that waited, also those made before a change of
  /// another file that did reach the disk. The worst that can come of it: the files in [unwritten] got nothing.
  void endProcess({int losing = 0, int queued = 0, Set<String> unwritten = const <String>{}}) {
    int from(int last) => _applied.length <= last ? 0 : _applied.length - last;
    final Set<FakePrefsFile> cut = <FakePrefsFile>{for (final (FakePrefsFile f, _) in _applied.skip(from(losing))) f};
    for (int i = _applied.length - 1; i >= 0; i--) {
      final (FakePrefsFile f, void Function() undo) = _applied[i];
      if (unwritten.any((String name) => files[name] == f) || i >= from(max(losing, queued)) && cut.contains(f)) undo();
    }
    _applied.clear();
    for (final void Function() undo in _unsaved.reversed) {
      undo();
    }
    _unsaved.clear();
    killAfter = null;
    steps = 0;
  }

  /// Everything stored on the phone, as `file[form] entry` -> value.
  Map<String, String> dump() => <String, String>{
        for (final MapEntry<String, FakePrefsFile> f in files.entries) ...<String, String>{
          for (final MapEntry<String, String> e in f.value.plain.entries) '${f.key}[plain] ${e.key}': e.value,
          for (final MapEntry<String, String> e in f.value.encrypted.entries) '${f.key}[encrypted] ${e.key}': e.value,
        },
      };
}

/// flutter_secure_storage 9.2.4 on Android, one instance per Flutter engine (FlutterSecureStorage.java):
///
///  * the file name and the key prefix are fields of the instance. A call replaces them only when it passes a
///    non-empty value, so a call without them lands in whatever file the call before it used;
///  * a call with `encryptedSharedPreferences` first MOVES every entry of that prefix from the plain form of the
///    file into the encrypted one, where a call without the option never finds it again;
///  * when EncryptedSharedPreferences cannot be opened once, the instance uses the plain form of every file until
///    the process ends, and says nothing.
///
/// Calls run one after the other on a worker thread; the answers come later ([_moment]).
class FakeAndroidSecureStorage extends FlutterSecureStoragePlatform {
  FakeAndroidSecureStorage(this.phone);
  final FakePhone phone;

  String _file = 'FlutterSecureStorage';
  String _prefix = 'VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg';
  bool _encryptedFailed = false;
  bool _stuck = false;

  /// `method file key` of every call, in the order the worker thread ran them.
  final List<String> calls = <String>[];

  /// The files any call used.
  Set<String> get used => <String>{for (final String c in calls) c.split(' ')[1]};

  Future<T> _run<T>(String method, Map<String, String> options, String key, T Function(FakePrefsFile f, bool encrypted) body) {
    if (_stuck || !phone.step()) return Completer<T>().future;
    final String file = options['sharedPreferencesName'] ?? '', prefix = options['preferencesKeyPrefix'] ?? '';
    if (file.isNotEmpty) _file = file;
    if (prefix.isNotEmpty) _prefix = prefix;
    calls.add('$method $_file $key'.trim());
    if (phone.stuck.contains(_file)) {
      _stuck = true;
      return Completer<T>().future;
    }
    final FakePrefsFile f = phone.file(_file);
    bool encrypted = options['encryptedSharedPreferences'] == 'true' && !_encryptedFailed;
    if (encrypted && (phone.brokenKeysets.contains(_file) || phone.full && !f.onDisk)) {
      _encryptedFailed = true;
      encrypted = false;
    }
    if (encrypted) {
      f.onDisk = true;
      for (final String k in f.plain.keys.toList()) {
        if (!k.contains(_prefix)) continue;
        phone.put(f, f.encrypted, k, f.plain[k]!);
        phone.remove(f, f.plain, k);
      }
    }
    try {
      final T r = body(f, encrypted);
      return _moment().then((_) => r);
    } on PlatformException catch (e) {
      return _moment().then((_) => throw e);
    }
  }

  String _name(String key) => '${_prefix}_$key';

  @override
  Future<bool> containsKey({required String key, required Map<String, String> options}) => _run('containsKey', options, key,
      (FakePrefsFile f, bool enc) => (enc ? f.encrypted : f.plain).containsKey(_name(key)));

  @override
  Future<String?> read({required String key, required Map<String, String> options}) =>
      _run('read', options, key, (FakePrefsFile f, bool enc) => (enc ? f.encrypted : f.plain)[_name(key)]);

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) =>
      _run('readAll', options, '', (FakePrefsFile f, bool enc) {
        // EncryptedSharedPreferences.getAll() cannot decrypt the name of an entry it did not write.
        if (enc && f.plain.isNotEmpty) {
          throw PlatformException(code: 'Exception encountered', message: 'readAll', details: 'Could not decrypt key.');
        }
        return <String, String>{
          for (final MapEntry<String, String> e in (enc ? f.encrypted : f.plain).entries)
            if (e.key.contains(_prefix)) e.key.replaceFirst('${_prefix}_', ''): e.value,
        };
      });

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) => _run(
      'write', options, key, (FakePrefsFile f, bool enc) => phone.put(f, enc ? f.encrypted : f.plain, _name(key), value));

  @override
  Future<void> delete({required String key, required Map<String, String> options}) =>
      _run('delete', options, key, (FakePrefsFile f, bool enc) {
        if (!phone.ignoresDeletes.contains(_file)) phone.remove(f, enc ? f.encrypted : f.plain, _name(key));
      });

  @override
  Future<void> deleteAll({required Map<String, String> options}) => _run('deleteAll', options, '', (FakePrefsFile f, bool enc) {
        // Without the option the whole file goes, whatever is in it.
        for (final String k in f.encrypted.keys.toList()) {
          phone.remove(f, f.encrypted, k);
        }
        if (enc) return;
        for (final String k in f.plain.keys.toList()) {
          phone.remove(f, f.plain, k);
        }
      });
}

/// What passes before an answer reaches the isolate that asked: a moment, or whatever its zone names
/// (`zoneValues: {#beforeAnswer: Future<void> Function()}`). A test can let the other isolate do something there.
Future<void> _moment() =>
    (Zone.current[#beforeAnswer] as Future<void> Function()?)?.call() ?? Future<void>.delayed(Duration.zero);

/// Gives every zone the engine it runs in: code under test that uses the one platform instance can then play two
/// isolates at once (`runZoned(..., zoneValues: {#engine: other})`).
class FakeEngines extends FlutterSecureStoragePlatform {
  FakeEngines(this.main);
  final FakeAndroidSecureStorage main;
  FakeAndroidSecureStorage get _here => Zone.current[#engine] as FakeAndroidSecureStorage? ?? main;

  @override
  Future<bool> containsKey({required String key, required Map<String, String> options}) =>
      _here.containsKey(key: key, options: options);
  @override
  Future<String?> read({required String key, required Map<String, String> options}) => _here.read(key: key, options: options);
  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) => _here.readAll(options: options);
  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) =>
      _here.write(key: key, value: value, options: options);
  @override
  Future<void> delete({required String key, required Map<String, String> options}) => _here.delete(key: key, options: options);
  @override
  Future<void> deleteAll({required Map<String, String> options}) => _here.deleteAll(options: options);
}

/// The app's ordinary preferences on the same phone. Unlike the plugin above they are written with `commit()`: on
/// disk when the call returns. The answers take a moment too: another isolate may change something before they come.
class FakePhonePrefs extends InMemorySharedPreferencesStore {
  FakePhonePrefs(this.phone, [Map<String, Object> data = const <String, Object>{}]) : super.withData(data);
  final FakePhone phone;

  Future<T> _later<T>(Future<T> done) async {
    final T answer = await done;
    await _moment();
    return answer;
  }

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) => _later(super.getAllWithParameters(parameters));

  /// Makes one change. Without room for it, it is only in the memory of this process, and `commit()` says so.
  Future<bool> _commit(String key, Future<bool> Function() change) async {
    if (!phone.step()) return Completer<bool>().future;
    final bool room = !phone.full && !phone.almostFull;
    if (room) {
      phone._unsaved.clear(); // the whole file is written, with whatever had no room before
    } else {
      final Object? before = (await super.getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: ''))))[key];
      phone._unsaved.add(() => before == null ? super.remove(key) : super.setValue('', key, before));
    }
    return await _later(change()) && room;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _commit(key, () => super.setValue(valueType, key, value));

  @override
  Future<bool> remove(String key) => _commit(key, () => super.remove(key));
}
