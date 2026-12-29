import 'dart:typed_data';

import 'e2ee_api.dart';
import 'e2ee_crypto.dart';
import 'e2ee_models.dart';
import 'e2ee_trust.dart';

/// What the key log says about a key or a circle key, see [KeyAuthority].
enum KeyVerdict {
  /// The log backs it.
  genuine,

  /// The log was read and does not back it.
  refused,

  /// The log could not be read, or does not hold together: nothing new is accepted, nothing is held against the key.
  unavailable,
}

class KeyCheck {
  const KeyCheck(this.verdict, [this.reason = '', this.removed = false]);
  static const KeyCheck genuine = KeyCheck(KeyVerdict.genuine);
  static const KeyCheck unavailable = KeyCheck(KeyVerdict.unavailable, 'the key log could not be checked');
  final KeyVerdict verdict;

  /// Why it was refused, in words for the diagnostics.
  final String reason;

  /// Refused only because its owner removed or replaced it since: nothing suspicious.
  final bool removed;
  bool get ok => verdict == KeyVerdict.genuine;
}

/// Lookups over a verified key log (every entry's hash link and signature were checked by [verifyLogSlice]).
class KeyLogIndex {
  KeyLogIndex(this.entries) {
    for (final LogEntry e in entries) {
      if (e.redacted) {
        _redacted.add(e);
        continue;
      }
      final String? user = e.userId, subject = e.subjectId, actor = e.actorDeviceId;
      if (user == null) continue;
      switch (e.action) {
        case E2ee.actRegister || E2ee.actRecovery || E2ee.actReset || E2ee.actRotate:
          if (subject == null) break;
          (_registrations[subject] ??= <LogEntry>[]).add(e);
          _firstKey.putIfAbsent(user, () => e.seq);
          if (e.action == E2ee.actReset) (_resets[user] ??= <int>[]).add(e.seq);
          // A rotation retires the key that signed it.
          if (e.action == E2ee.actRotate && actor != null) (_retired['$user/$actor'] ??= <int>[]).add(e.seq);
        case E2ee.actRevoke:
          if (subject != null) (_retired['$user/$subject'] ??= <int>[]).add(e.seq);
        case E2ee.actServerAttach:
          if (subject != null) (_attached['$user/$subject'] ??= <int>[]).add(e.seq);
        case E2ee.actEnable || E2ee.actEpoch:
          _epochs.add(e);
      }
    }
  }

  final List<LogEntry> entries;
  final List<LogEntry> _redacted = <LogEntry>[];
  final Map<String, List<LogEntry>> _registrations = <String, List<LogEntry>>{}; // device
  final Map<String, List<int>> _retired = <String, List<int>>{}; // user/device
  final Map<String, List<int>> _attached = <String, List<int>>{}; // user/device
  final Map<String, List<int>> _resets = <String, List<int>>{}; // user
  final Map<String, int> _firstKey = <String, int>{}; // user
  final List<LogEntry> _epochs = <LogEntry>[];

  /// The seq of the redacted entry that is exactly [msg] signed with [sig] (its hash covers both), or null.
  Future<int?> _redactedSeq(Uint8List msg, Uint8List sig) async {
    for (final LogEntry e in _redacted) {
      if (E2ee.constEq(await E2ee.logEntryHash(e.prevHash, e.seq, msg, sig), e.entryHash)) return e.seq;
    }
    return null;
  }

  /// Where [d] was registered, or null when the log has no entry that matches the record field for field. A device id
  /// that was registered twice is never matched.
  Future<int?> registrationSeq(DeviceKey d) async {
    final Uint8List ref = E2ee.unhex(d.fingerprint);
    final List<LogEntry>? l = _registrations[d.deviceId];
    if (l != null) {
      if (l.length != 1) return null;
      final LogEntry e = l.single;
      if (e.action != d.registrationAction || e.userId != d.userId || e.actorDeviceId != d.registeredByDeviceId) return null;
      if (e.ref == null || e.signature == null || e.actorPub == null) return null;
      final bool same = E2ee.constEq(e.ref!, ref) &&
          E2ee.constEq(e.signature!, d.registrationSignature) &&
          E2ee.constEq(e.actorPub!, d.registeredByPub);
      return same ? e.seq : null;
    }
    return _redactedSeq(
        E2ee.logActionMessage(d.registrationAction, d.userId, d.registeredByDeviceId, subjectId: d.deviceId, ref: ref), d.registrationSignature);
  }

  /// Where the epoch record [r] of [circleId] stands in the log, or null when it is not there.
  Future<int?> epochSeq(String circleId, EpochRecord r) async {
    for (final LogEntry e in _epochs) {
      if (e.circleId != circleId || e.epoch != r.epoch || e.action != r.action) continue;
      if (e.userId != r.publisherUserId || e.actorDeviceId != r.publisherDeviceId) continue;
      if (e.ref == null || e.signature == null || e.actorPub == null) continue;
      if (E2ee.constEq(e.ref!, r.commitment) && E2ee.constEq(e.signature!, r.signature) && E2ee.constEq(e.actorPub!, r.publisherPub)) return e.seq;
    }
    return _redactedSeq(
        E2ee.logActionMessage(r.action, r.publisherUserId, r.publisherDeviceId, circleId: circleId, epoch: r.epoch, ref: r.commitment), r.signature);
  }

  /// When the key [deviceId] of [userId], registered at [since], stopped being valid: removed, replaced by a rotation, or
  /// swept away by a reset of its owner (unless the reset kept it with a signed re-attachment). Null while it is valid.
  int? retiredAt(String userId, String deviceId, int since) {
    int? at;
    void note(int seq) {
      if (seq > since && (at == null || seq < at!)) at = seq;
    }

    _retired['$userId/$deviceId']?.forEach(note);
    final List<int> kept = _attached['$userId/$deviceId'] ?? const <int>[];
    for (final int r in _resets[userId] ?? const <int>[]) {
      if (!kept.any((int a) => a > r)) note(r);
    }
    return at;
  }

  /// Whether the log shows [pub] as a key [userId] registered for [deviceId] by itself (a root key) before entry
  /// [before], still valid then. Used for a key the circle state no longer lists.
  bool selfRegistered(String userId, String deviceId, Uint8List pub, int before) {
    final List<LogEntry>? l = _registrations[deviceId];
    if (l == null || l.length != 1) return false;
    final LogEntry e = l.single;
    if (e.userId != userId || e.actorDeviceId != deviceId || e.seq >= before || e.actorPub == null) return false;
    if (!E2ee.constEq(e.actorPub!, pub) || !_rootAllowed(e.action, userId, e.seq)) return false;
    final int? gone = retiredAt(userId, deviceId, e.seq);
    return gone == null || gone > before;
  }

  /// A key may vouch for itself only as its owner's first key, or as a reset (which everyone sees as such).
  bool _rootAllowed(int? action, String userId, int seq) =>
      action == E2ee.actReset || (action == E2ee.actRegister && (_firstKey[userId] ?? seq) >= seq);

  /// Follows the vouchers of [d] through the log to a key its owner registered themselves. [known]: the key records of
  /// the circle by device id. Returns where [d] was registered, or why it does not hold.
  Future<({int? seq, String reason})> standing(DeviceKey d, Map<String, DeviceKey> known) async {
    ({int? seq, String reason}) no(String why) => (seq: null, reason: why);
    DeviceKey cur = d;
    int? first;
    int childSeq = 0;
    for (int depth = 0; depth < 64; depth++) {
      if (!await verifyRegistration(cur)) return no('a registration signature does not verify');
      final int? seq = await registrationSeq(cur);
      if (seq == null) return no('the registration is not in the key log');
      if (depth == 0) {
        first = seq;
      } else {
        if (seq >= childSeq) return no('the vouching key is younger than the key it vouches for');
        final int? gone = retiredAt(cur.userId, cur.deviceId, seq);
        if (gone != null && gone < childSeq) return no('the vouching key was already removed');
      }
      if (cur.isRoot) {
        return _rootAllowed(cur.registrationAction, cur.userId, seq)
            ? (seq: first, reason: '')
            : no('a key vouches for itself although its owner had keys before');
      }
      final DeviceKey? v = known[cur.registeredByDeviceId];
      if (v == null) {
        return selfRegistered(cur.userId, cur.registeredByDeviceId, cur.registeredByPub, seq)
            ? (seq: first, reason: '')
            : no('the vouching key is unknown');
      }
      if (v.userId != cur.userId || !E2ee.constEq(v.edPub, cur.registeredByPub)) return no('the vouching key does not match');
      final bool mayVouch = v.kind == 'device' || v.kind == 'recovery' || (cur.registrationAction == E2ee.actRotate && v.kind == cur.kind);
      if (!mayVouch) return no('a key of this kind cannot add keys');
      childSeq = seq;
      cur = v;
    }
    return no('the chain of vouching keys is too long');
  }
}

/// Decides from the signed key log, not from what the server says, whether a key belongs to the person it is shown for and
/// whether a circle key really comes from a phone of the person who published it.
///
/// The log is read once and then only its new entries (paged, kept in memory). It is checked for being consistent in
/// itself; comparing it with the head this phone remembered is the job of `E2eeService.syncLog`, which raises an alarm.
/// A server restored from a backup therefore warns, but does not make the circle go dark.
///
/// Limits: the kind of a key and the roles of the members are the server's word (the log does not sign them), and a key
/// reset looks the same whoever made it. Those cases stay visible (member list, alarms, safety numbers), not impossible.
class KeyAuthority {
  KeyAuthority({required this.api, DateTime Function()? now}) : _now = now ?? DateTime.now;
  final E2eeApi api;
  final DateTime Function() _now;

  /// How long an already checked answer is given without looking for new log entries.
  static const Duration freshFor = Duration(minutes: 10);

  /// How long a refusal is repeated without asking the server again.
  static const Duration refusalFor = Duration(seconds: 30);

  KeyLogIndex? _index;
  DateTime? _syncedAt;
  DateTime? _fullAt;
  final Map<String, KeyCheck> _checked = <String, KeyCheck>{};
  final Map<String, DateTime> _refusedAt = <String, DateTime>{};
  Future<void> _lock = Future<void>.value();

  /// Reads what is new in the log ([full]: all of it again). Null when it does not hold together. Throws when the server
  /// cannot be reached.
  Future<KeyLogIndex?> sync({bool full = false}) {
    final Future<KeyLogIndex?> r = _lock.then((_) => _sync(full));
    _lock = r.then<void>((_) {}, onError: (Object _) {});
    return r;
  }

  Future<KeyLogIndex?> _sync(bool full) async {
    final KeyLogIndex? old = _index;
    List<LogEntry> have = full || old == null ? const <LogEntry>[] : old.entries;
    List<LogEntry>? got = await _fetch(have);
    if (got == null && have.isNotEmpty) {
      // It does not continue what this phone read before (for example a restored server): read it from the start.
      have = const <LogEntry>[];
      got = await _fetch(have);
    }
    if (got == null) return null;
    if (have.isEmpty) _fullAt = _now();
    _syncedAt = _now();
    if (old != null && have.isNotEmpty && got.length == old.entries.length) return old;
    _checked.clear();
    return _index = KeyLogIndex(got);
  }

  Future<List<LogEntry>?> _fetch(List<LogEntry> have) async {
    final List<LogEntry> all = List<LogEntry>.of(have);
    for (int page = 0; page < 2000; page++) {
      final LogEntry? last = all.isEmpty ? null : all.last;
      final ({List<LogEntry> entries, LogHead head}) r = await api.log(last == null ? 0 : last.seq - 1);
      if (r.entries.isEmpty) return last == null && r.head.seq == 0 ? all : null;
      if (last != null && (r.entries.first.seq != last.seq || r.head.seq < last.seq)) return null;
      LogHead? pin = last == null ? null : LogHead(last.seq, last.entryHash);
      // In small steps, so a long log does not hold up the screen.
      for (int from = 0; from < r.entries.length; from += 24) {
        final List<LogEntry> part = r.entries.sublist(from == 0 ? 0 : from - 1, from + 24 > r.entries.length ? r.entries.length : from + 24);
        final LogHead end = LogHead(part.last.seq, part.last.entryHash);
        if (!(await verifyLogSlice(pinned: pin, entries: part, head: end)).ok) return null;
        pin = end;
        if (r.entries.length > 48) await Future<void>.delayed(Duration.zero);
      }
      final int before = all.length;
      all.addAll(r.entries.where((LogEntry e) => last == null || e.seq > last.seq));
      if (all.last.seq >= r.head.seq) return E2ee.constEq(all.last.entryHash, r.head.hash) ? all : null;
      if (all.length == before) return null; // the head promises more than the server hands out
    }
    return null;
  }

  /// Runs [f] on the log; when it says no, on the newest log, and then on the log read again from the start (entries that
  /// were redacted before this account joined a circle are readable afterwards).
  Future<KeyCheck> _settle(Future<KeyCheck> Function(KeyLogIndex i) f) async {
    final KeyLogIndex? i = _index;
    final DateTime? at = _syncedAt;
    if (i != null && at != null && _now().difference(at) < freshFor) {
      final KeyCheck c = await f(i);
      if (c.ok) return c;
    }
    KeyLogIndex? n = await sync();
    if (n == null) return KeyCheck.unavailable;
    final KeyCheck c = await f(n);
    final DateTime? fullAt = _fullAt;
    if (c.ok || (fullAt != null && _now().difference(fullAt) < const Duration(minutes: 1))) return c;
    n = await sync(full: true);
    if (n == null) return KeyCheck.unavailable;
    return f(n);
  }

  static Map<String, DeviceKey> _records(CircleE2eeState st) => <String, DeviceKey>{
        for (final DeviceKey d in st.formerDevices) d.deviceId: d,
        for (final DeviceKey d in st.allDevices) d.deviceId: d,
      };

  /// Whether [d] is a key of its owner that is in the log and still valid. Never throws.
  Future<KeyCheck> check(DeviceKey d, CircleE2eeState st) async {
    final String k = '${d.deviceId}/${d.userId}/${d.fingerprint}/${E2ee.b64(d.registrationSignature)}';
    final DateTime? no = _refusedAt[k];
    if (no != null && _now().difference(no) < refusalFor && _checked[k] != null) return _checked[k]!;
    try {
      final Map<String, DeviceKey> known = _records(st);
      final KeyCheck c = await _settle((KeyLogIndex i) async {
        final KeyCheck? seen = _checked[k];
        if (seen != null && seen.ok) return seen;
        final ({int? seq, String reason}) s = await i.standing(d, known);
        final KeyCheck r = s.seq == null
            ? KeyCheck(KeyVerdict.refused, s.reason)
            : i.retiredAt(d.userId, d.deviceId, s.seq!) != null
                ? const KeyCheck(KeyVerdict.refused, 'the key was removed', true)
                : KeyCheck.genuine;
        if (r.ok) _checked[k] = r;
        return r;
      });
      if (c.verdict == KeyVerdict.refused) {
        _checked[k] = c;
        _refusedAt[k] = _now();
      } else {
        _refusedAt.remove(k);
      }
      return c;
    } catch (_) {
      return KeyCheck.unavailable;
    }
  }

  /// Whether the key inside the wrap [w] of [circleId] may be used: its epoch record [rec] is in the log, was published by
  /// a phone that was a valid key of its owner at that time, and the wrap was made by a phone of the publisher or by a
  /// key of the recipient ([ownUserId]). A phone may have been removed since. A publisher who is gone (account deleted, or
  /// [publisherStrange]: this phone never saw them in the circle) is only accepted when an own key passed the circle key on:
  /// that phone took it while the publisher was there. Throws when the server cannot be reached.
  Future<KeyCheck> authorizeWrap(CircleE2eeState st, WrapRecord w, EpochRecord rec, {required String ownUserId, bool publisherStrange = false}) async {
    final Map<String, DeviceKey> known = _records(st);
    KeyCheck no(String why) => KeyCheck(KeyVerdict.refused, why);
    return _settle((KeyLogIndex i) async {
      final int? at = await i.epochSeq(st.circleId, rec);
      if (at == null) return no('the new key is not in the key log');
      final bool byOwnKey = await _wrappedByOwnKey(i, w, known, ownUserId);
      if (publisherStrange && !byOwnKey) return no('the publisher was never a member');
      final DeviceKey? p = known[rec.publisherDeviceId];
      if (p == null) {
        if (!byOwnKey && !i.selfRegistered(rec.publisherUserId, rec.publisherDeviceId, rec.publisherPub, at)) return no('the publisher\'s phone is unknown');
      } else {
        if (p.userId != rec.publisherUserId || !E2ee.constEq(p.edPub, rec.publisherPub)) return no('the publisher\'s key does not match');
        if (p.kind != 'device') return no('the publisher is not a phone');
        final ({int? seq, String reason}) s = await i.standing(p, known);
        if (s.seq == null) return no('publisher: ${s.reason}');
        final int? gone = i.retiredAt(p.userId, p.deviceId, s.seq!);
        if (s.seq! >= at || (gone != null && gone < at)) return no('the publisher\'s phone was not valid at that time');
      }
      if (w.wrapperDeviceId == rec.publisherDeviceId) {
        return E2ee.constEq(w.wrapperEdPub, rec.publisherPub) ? KeyCheck.genuine : no('the sender\'s key does not match');
      }
      final DeviceKey? s = known[w.wrapperDeviceId];
      if (s == null) {
        for (final String u in <String>{rec.publisherUserId, ownUserId}) {
          if (i.selfRegistered(u, w.wrapperDeviceId, w.wrapperEdPub, i.entries.last.seq + 1)) return KeyCheck.genuine;
        }
        return no('the sender\'s phone is unknown');
      }
      if (s.userId != rec.publisherUserId && s.userId != ownUserId) return no('the sender is neither the publisher nor you');
      if (!E2ee.constEq(s.edPub, w.wrapperEdPub)) return no('the sender\'s key does not match');
      if (s.kind != 'device' && !(s.kind == 'recovery' && s.userId == ownUserId)) return no('the sender is not a phone');
      final ({int? seq, String reason}) t = await i.standing(s, known);
      return t.seq == null ? no('sender: ${t.reason}') : KeyCheck.genuine;
    });
  }

  /// Whether [w] was made by a phone or the recovery key of [ownUserId] that the log backs, with no reset of that account
  /// since the receiving key was registered (a reset does not prove who made it).
  Future<bool> _wrappedByOwnKey(KeyLogIndex i, WrapRecord w, Map<String, DeviceKey> known, String ownUserId) async {
    final DeviceKey? s = known[w.wrapperDeviceId], me = known[w.recipientDeviceId];
    if (s == null || me == null || s.userId != ownUserId || me.userId != ownUserId) return false;
    if ((s.kind != 'device' && s.kind != 'recovery') || !E2ee.constEq(s.edPub, w.wrapperEdPub)) return false;
    final int? mine = await i.registrationSeq(me);
    if (mine == null || (i._resets[ownUserId] ?? const <int>[]).any((int r) => r > mine)) return false;
    return (await i.standing(s, known)).seq != null;
  }
}
