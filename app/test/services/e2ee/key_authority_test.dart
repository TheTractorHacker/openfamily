// The phone takes circle keys, senders and recipients only when the signed key log backs them, and an honest server is
// never refused (removed phones, people who left, redacted and paged logs).
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/services/e2ee/e2ee_crypto.dart';
import 'package:openfamily/services/e2ee/e2ee_models.dart';
import 'package:openfamily/services/e2ee/e2ee_service.dart';
import 'package:openfamily/services/e2ee/e2ee_trust.dart';
import 'package:openfamily/services/e2ee/e2ee_vault.dart';
import 'package:openfamily/services/e2ee/key_authority.dart';
import 'package:openfamily/services/e2ee/private_runtime.dart';

import '../../support/fake_e2ee_server.dart';

const String uA = '11111111-1111-4111-8111-111111111111';
const String uB = '22222222-2222-4222-8222-222222222222';
const String uC = '33333333-3333-4333-8333-333333333333';
const String circle = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';

class Phone {
  Phone(FakeE2eeServer server, this.userId) : trust = TrustStore(MemoryTrustKv()) {
    svc = E2eeService(api: server.client(userId), vault: MemoryVault(), trust: trust, userIdProvider: () async => userId);
  }
  final String userId;
  final TrustStore trust;
  late final E2eeService svc;
}

/// A key pair with a registration record signed by [by] (by itself when null).
class MadeKey {
  MadeKey(this.record, this.edSeed);
  final DeviceKey record;
  final Uint8List edSeed;

  static Future<MadeKey> make(String user, {LocalIdentity? by, String kind = 'device', int action = E2ee.actRegister}) async {
    final (Uint8List es, Uint8List xs) = await E2ee.deriveIdentity(E2ee.randomBytes(32));
    final Uint8List ed = await E2ee.edPublicFromSeed(es), x = await E2ee.xPublicFromSecret(xs);
    final Uint8List fp = await E2ee.fingerprint(ed, x);
    final String id = E2ee.newUuid();
    final String actor = by?.deviceId ?? id;
    final Uint8List sig = await E2ee.sign(by?.edSeed ?? es, E2ee.logActionMessage(action, user, actor, subjectId: id, ref: fp));
    return MadeKey(
        DeviceKey(
            deviceId: id, userId: user, kind: kind, edPub: ed, xPub: x, fingerprint: E2ee.hex(fp), digits: '', short: '',
            registeredByDeviceId: actor, registeredByPub: by?.edPub ?? ed, registrationAction: action, registrationSignature: sig,
            initial: false, label: '', createdAt: DateTime.now().toUtc(), approved: true),
        es);
  }

  Future<void> log(FakeE2eeServer s) => s.appendLog(record.registrationAction, record.userId, record.registeredByDeviceId, record.registeredByPub,
      subjectId: record.deviceId, ref: E2ee.unhex(record.fingerprint), sig: record.registrationSignature);
}

void main() {
  late FakeE2eeServer server;
  late Phone a, b;

  setUp(() async {
    server = FakeE2eeServer()..names.addAll(<String, String>{uA: 'Alice', uB: 'Bob', uC: 'Cleo'});
    server.circle(circle, members: <String>[uA, uB], admin: uA);
    a = Phone(server, uA);
    b = Phone(server, uB);
    await a.svc.registerThisDevice();
    await b.svc.registerThisDevice();
    await a.svc.enableCircle(circle);
  });

  /// Shows [d] next to the real keys of its user.
  void list(DeviceKey d) {
    server.stateOverride = (String _, CircleE2eeState st) => CircleE2eeState(
          circleId: st.circleId, mode: st.mode, epoch: st.epoch, rekeyRequired: st.rekeyRequired, epochs: st.epochs, createdBy: st.createdBy,
          formerDevices: st.formerDevices,
          members: <CircleE2eeMember>[
            for (final CircleE2eeMember m in st.members)
              CircleE2eeMember(userId: m.userId, name: m.name, role: m.role, devices: <DeviceKey>[...m.devices, if (m.userId == d.userId) d]),
          ],
        );
  }

  /// Epoch 2 published by [k], with a wrap for Bob's phone. Everything is signed correctly with that key.
  Future<void> publish(MadeKey k, {bool logged = true}) async {
    final FakeCircle fc = server.circles[circle]!;
    final LocalIdentity bob = (await b.svc.identity())!;
    final Uint8List key = E2ee.randomBytes(32);
    final Uint8List commit = await E2ee.keyCommitment(key, circle, 2);
    final String pub = k.record.deviceId;
    final Uint8List sig = await E2ee.sign(k.edSeed, E2ee.logActionMessage(E2ee.actEpoch, k.record.userId, pub, circleId: circle, epoch: 2, ref: commit));
    fc.epochRecords[2] = EpochRecord(
        epoch: 2, action: E2ee.actEpoch, publisherUserId: k.record.userId, publisherDeviceId: pub, publisherPub: k.record.edPub, commitment: commit, signature: sig);
    fc.epoch = 2;
    final Uint8List blob = await E2ee.wrap(key, bob.xPub, E2ee.wrapAad(circle, 2, bob.deviceId, pub));
    fc.wraps['2/${bob.deviceId}'] = WrapRecord(
        epoch: 2, recipientDeviceId: bob.deviceId, wrapperDeviceId: pub, wrapperEdPub: k.record.edPub, blob: blob,
        signature: await E2ee.sign(k.edSeed, E2ee.wrapSigMessage(circle, 2, bob.deviceId, pub, blob)));
    if (logged) await server.appendLog(E2ee.actEpoch, k.record.userId, pub, k.record.edPub, circleId: circle, epoch: 2, ref: commit, sig: sig);
  }

  Future<void> expectRefused() async {
    expect(await b.svc.syncCircleKeys(circle), 0);
    expect(b.svc.rejectedWraps, 1);
    expect(await b.svc.circleKey(circle, 2), isNull);
    expect(await b.svc.circleKey(circle, 1), isNotNull, reason: 'the key in use stays');
    final List<E2eeAlarm> kept = await b.trust.unseenAlarms();
    expect(kept.single.kind, AlarmKind.circleKeyRefused);
    expect(kept.single.severe, isTrue);
  }

  group('a circle key', () {
    test('of a listed key that is not in the key log is refused', () async {
      expect(await b.svc.syncCircleKeys(circle), 1);
      final MadeKey k = await MadeKey.make(uA);
      list(k.record);
      await publish(k);
      await expectRefused();
    });

    test('whose epoch is not in the key log is refused', () async {
      expect(await b.svc.syncCircleKeys(circle), 1);
      final LocalIdentity alice = (await a.svc.identity())!;
      await publish(MadeKey(server.activeOf(uA).single, alice.edSeed), logged: false);
      await expectRefused();
    });

    test('of a second key that vouches for itself without being a reset is refused', () async {
      expect(await b.svc.syncCircleKeys(circle), 1);
      final MadeKey k = await MadeKey.make(uA);
      await k.log(server);
      list(k.record);
      await publish(k);
      await expectRefused();
    });

    test('of a web viewer key is refused, and so is that of a key a web viewer vouched for', () async {
      expect(await b.svc.syncCircleKeys(circle), 1);
      final MadeKey web = await MadeKey.make(uA, by: await a.svc.identity(), kind: 'web');
      await web.log(server);
      list(web.record);
      await publish(web);
      await expectRefused();
      final CircleE2eeState st = await b.svc.api.circleState(circle);
      final KeyLogIndex i = (await b.svc.keyAuthority.sync())!;
      final MadeKey child = await MadeKey.make(uA);
      final Uint8List sig = await E2ee.sign(web.edSeed,
          E2ee.logActionMessage(E2ee.actRegister, uA, web.record.deviceId, subjectId: child.record.deviceId, ref: E2ee.unhex(child.record.fingerprint)));
      final DeviceKey vouched = DeviceKey(
          deviceId: child.record.deviceId, userId: uA, kind: 'device', edPub: child.record.edPub, xPub: child.record.xPub, fingerprint: child.record.fingerprint,
          digits: '', short: '', registeredByDeviceId: web.record.deviceId, registeredByPub: web.record.edPub, registrationAction: E2ee.actRegister,
          registrationSignature: sig, initial: false, label: '', createdAt: DateTime.now().toUtc());
      await MadeKey(vouched, child.edSeed).log(server);
      expect(i.entries.length, server.log.length - 1);
      final KeyCheck c = await b.svc.keyAuthority.check(vouched, st);
      expect(c.verdict, KeyVerdict.refused);
    });

    test('of someone who was never seen in the circle is refused', () async {
      expect(await b.svc.syncCircleKeys(circle), 1);
      final MadeKey ghost = await MadeKey.make(uC);
      await ghost.log(server);
      await publish(ghost);
      await expectRefused();
    });

    test('is taken from an honest admin: paged log, redacted entries, the publisher reset their keys since', () async {
      server.logPage = 2;
      server.redact = (String user, Map<String, dynamic> e) => user == uB && e['user'] == uA;
      await Phone(server, uA).svc.registerThisDevice(reset: true);
      expect(await b.svc.syncCircleKeys(circle), 1);
      expect(b.svc.rejectedWraps, 0);
      expect(await b.trust.keptAlarms(), isEmpty);
    });

    test('is taken after the publisher left, when this phone knew them', () async {
      expect(await b.svc.syncCircleKeys(circle), 1);
      await a.svc.bumpEpoch(circle);
      server.circles[circle]!.members.remove(uA);
      expect(await b.svc.syncCircleKeys(circle), 1);
      expect(await b.trust.keptAlarms(), isEmpty);
    });

    test('of a publisher who is gone is taken when an own phone passes it on', () async {
      expect(await b.svc.syncCircleKeys(circle), 1);
      final Phone b2 = Phone(server, uB);
      final LinkRequestInfo info = await b.svc.inspectLinkRequest(await b2.svc.createLinkRequest());
      await b2.svc.registerThisDevice(approval: b2.svc.parseApproval(await b.svc.approveLinkRequest(info)));
      server.removeMember(circle, uA);
      server.keys.remove(uA); // the account was deleted, so its entries are redacted too
      server.redact = (String user, Map<String, dynamic> e) => e['user'] == uA;
      expect(await b2.svc.syncCircleKeys(circle), 0); // nobody gave it a key yet; it now knows who is in the circle
      expect((await b.svc.processPending(circle)).wrapped, 1);
      expect(await b2.svc.syncCircleKeys(circle), 1);
      expect(await b2.trust.keptAlarms(), isEmpty);
    });

    test('of a stranger is refused when a reset of the own account passes it on', () async {
      expect(await b.svc.syncCircleKeys(circle), 1);
      final MadeKey ghost = await MadeKey.make(uC), reset = await MadeKey.make(uB, action: E2ee.actReset);
      await ghost.log(server);
      await publish(ghost);
      await reset.log(server);
      list(reset.record);
      final FakeCircle fc = server.circles[circle]!;
      final String dev = (await b.svc.identity())!.deviceId;
      final WrapRecord w = fc.wraps['2/$dev']!;
      fc.wraps['2/$dev'] = WrapRecord(
          epoch: 2, recipientDeviceId: dev, wrapperDeviceId: reset.record.deviceId, wrapperEdPub: reset.record.edPub, blob: w.blob,
          signature: await E2ee.sign(reset.edSeed, E2ee.wrapSigMessage(circle, 2, dev, reset.record.deviceId, w.blob)));
      final KeyCheck c = await b.svc.keyAuthority.authorizeWrap(
          await b.svc.api.circleState(circle), fc.wraps['2/$dev']!, fc.epochRecords[2]!, ownUserId: uB, publisherStrange: true);
      expect(c.verdict, KeyVerdict.refused);
    });

    test('that is older than the accepted one raises no alarm when it is refused', () async {
      expect(await b.svc.syncCircleKeys(circle), 1);
      final MadeKey ghost = await MadeKey.make(uC);
      await ghost.log(server);
      await publish(ghost);
      await a.svc.bumpEpoch(circle);
      expect(await b.svc.syncCircleKeys(circle), 1);
      expect(await b.svc.circleKey(circle, 2), isNull);
      expect(await b.svc.circleKey(circle, 3), isNotNull);
      expect(await b.trust.keptAlarms(), isEmpty);
    });

    test('is not replaced while the log cannot be read, so nobody is left out', () async {
      server.circles[circle]!.members.add(uC);
      await Phone(server, uC).svc.registerThisDevice(); // new: the log this phone read before does not know it
      server.logOverride = (entries: <LogEntry>[], head: LogHead(3, E2ee.randomBytes(32)));
      await expectLater(a.svc.bumpEpoch(circle), throwsA(isA<StateError>()));
      expect(server.circles[circle]!.epoch, 1);
      server.logOverride = null;
      expect(await a.svc.bumpEpoch(circle), 2);
      expect(await b.svc.syncCircleKeys(circle), 2);
    });

    test('is not judged while the log cannot be read, and taken once it can', () async {
      server.logOverride = (entries: <LogEntry>[], head: LogHead(3, E2ee.randomBytes(32)));
      expect(await b.svc.syncCircleKeys(circle), 0);
      expect(await b.trust.keptAlarms(), isEmpty, reason: 'nothing is held against the key');
      server.logOverride = null;
      expect(await b.svc.syncCircleKeys(circle), 1);
    });
  });

  group('the sender directory', () {
    StateSenderDirectory dir({TrustStore? trust}) =>
        StateSenderDirectory(server.client(uB), authority: KeyAuthority(api: server.client(uB)), trust: trust ?? b.trust);

    test('knows members whose key is in the log, not a key that is only listed', () async {
      final DeviceKey real = server.activeOf(uA).single;
      final MadeKey k = await MadeKey.make(uA);
      list(k.record);
      final StateSenderDirectory d = dir();
      expect((await d.sender(circle, real.deviceId))?.fingerprint, real.fingerprint);
      expect(await d.sender(circle, k.record.deviceId), isNull);
      expect((await b.trust.unseenAlarms()).single.kind, AlarmKind.senderKeyRefused);
    });

    test('keeps confirmed members when the log cannot be read, and lets a new one wait without an alarm', () async {
      final String id = server.activeOf(uA).single.deviceId;
      expect(await dir().sender(circle, id), isNotNull);
      server.logOverride = (entries: <LogEntry>[], head: LogHead(3, E2ee.randomBytes(32)));
      expect(await dir().sender(circle, id), isNotNull);
      expect(await dir(trust: TrustStore(MemoryTrustKv())).sender(circle, id), isNull);
      expect(await b.trust.keptAlarms(), isEmpty);
    });

    test('never counts a confirmed key for another person, also while the log cannot be read', () async {
      server.circles[circle]!.members.add(uC);
      final Phone c = Phone(server, uC);
      final DeviceKey k = await c.svc.registerThisDevice();
      final TrustStore t = TrustStore(MemoryTrustKv());
      expect((await dir(trust: t).sender(circle, k.deviceId))?.userId, uC);
      final MadeKey as = MadeKey(
          DeviceKey(
              deviceId: k.deviceId, userId: uA, kind: k.kind, edPub: k.edPub, xPub: k.xPub, fingerprint: k.fingerprint, digits: '', short: '',
              registeredByDeviceId: k.registeredByDeviceId, registeredByPub: k.registeredByPub, registrationAction: k.registrationAction,
              registrationSignature: k.registrationSignature, initial: true, label: '', createdAt: k.createdAt, approved: true),
          Uint8List(0));
      server.circles[circle]!.members.remove(uC);
      list(as.record);
      expect(await dir().sender(circle, k.deviceId), isNull);
      server.logOverride = (entries: <LogEntry>[], head: LogHead(3, E2ee.randomBytes(32)));
      expect(await dir(trust: t).sender(circle, k.deviceId), isNull);
    });

    test('takes the new phone of a member who reset their keys', () async {
      final StateSenderDirectory d = dir();
      expect(await d.sender(circle, server.activeOf(uA).single.deviceId), isNotNull);
      final DeviceKey fresh = await Phone(server, uA).svc.registerThisDevice(reset: true);
      expect(await dir().sender(circle, fresh.deviceId), isNotNull);
      expect(await b.trust.keptAlarms(), isEmpty);
    });
  });

  test('a key that is only listed never gets the circle key on its own', () async {
    final MadeKey k = await MadeKey.make(uB, by: await b.svc.identity());
    final FakeE2eeClient api = server.client(uA);
    final CircleE2eeState st = await api.circleState(circle);
    expect((await a.svc.keyAuthority.check(k.record, st)).verdict, KeyVerdict.refused);
    server.keys[uB]!.add(k.record);
    final PendingReport r = await a.svc.processPending(circle);
    expect(r.wrapped, 0);
    expect(r.refused.single.key.deviceId, k.record.deviceId);
    await k.log(server);
    expect((await a.svc.keyAuthority.check(k.record, st)).verdict, KeyVerdict.refused, reason: 'a refusal is repeated for a short while');
  });

  test('a history that was redacted when it was read is read again before a key is refused', () async {
    DateTime now = DateTime.utc(2026, 12, 1);
    final KeyAuthority k = KeyAuthority(api: server.client(uB), now: () => now);
    final MadeKey second = await MadeKey.make(uA, by: await a.svc.identity());
    server.redact = (String user, Map<String, dynamic> e) => true;
    await k.sync();
    await second.log(server);
    server.redact = null;
    now = now.add(const Duration(minutes: 5));
    // The voucher is not listed any more, so only the readable log can name it.
    final CircleE2eeState st = CircleE2eeState(circleId: circle, mode: 'private', epoch: 1, rekeyRequired: false, members: const <CircleE2eeMember>[]);
    expect((await k.check(second.record, st)).ok, isTrue);
  });

  group('alarms kept on the phone', () {
    test('another phone replacing the keys of this account is a severe alarm, the own reset is not', () async {
      await a.svc.syncLog();
      final Phone a2 = Phone(server, uA);
      await a2.svc.registerThisDevice(reset: true);
      await a.svc.syncLog();
      expect((await a.trust.unseenAlarms()).single.kind, AlarmKind.ownKeysReset);
      await a2.svc.syncLog();
      expect(await a2.trust.keptAlarms(), isEmpty);
    });

    test('are kept once, stay after being seen, and go when dismissed', () async {
      final TrustStore t = TrustStore(MemoryTrustKv());
      const E2eeAlarm x = E2eeAlarm(AlarmKind.circleKeyRefused, 'T', 'B', circleId: circle, seq: 4);
      await t.keepAlarms(<E2eeAlarm>[x]);
      await t.keepAlarms(<E2eeAlarm>[x]);
      expect(await t.unseenAlarms(), hasLength(1));
      await t.markAlarmsSeen();
      await t.keepAlarms(<E2eeAlarm>[x]);
      expect(await t.unseenAlarms(), isEmpty);
      expect((await t.keptAlarms()).single.id, x.id);
      await t.dropAlarm(x.id);
      expect(await t.keptAlarms(), isEmpty);
    });

    test('a long log is checked over several pages', () async {
      server.logPage = 1;
      final LogSync s = await b.svc.syncLog();
      expect(s.check.ok, isTrue);
      expect(s.head!.seq, server.log.length);
      await a.svc.bumpEpoch(circle);
      await a.svc.bumpEpoch(circle);
      server.logPage = 2;
      expect((await b.svc.syncLog()).head!.seq, server.log.length);
    });
  });

  test('the invite pins the key it names and what descends from it, not other listed keys', () async {
    final LocalIdentity alice = (await a.svc.identity())!;
    final MadeKey child = await MadeKey.make(uA, by: alice), other = await MadeKey.make(uA);
    server.stateOverride = (String _, CircleE2eeState st) => CircleE2eeState(
          circleId: st.circleId, mode: st.mode, epoch: st.epoch, rekeyRequired: st.rekeyRequired, epochs: st.epochs,
          members: <CircleE2eeMember>[
            CircleE2eeMember(userId: uA, name: 'Alice', role: 'admin', devices: <DeviceKey>[other.record, child.record, server.activeOf(uA).single]),
          ],
        );
    expect(await b.svc.checkInviter(circle, alice.fingerprintHex), uA);
    expect(await b.trust.verifiedFingerprints(uA), unorderedEquals(<String>[alice.fingerprintHex, child.record.fingerprint]));
    expect(await b.trust.isVerified(uB), isFalse);
  });

  test('a reset sends the password the server asks for; without it nothing changes', () async {
    server.resetPassword = 'pw';
    await expectLater(Phone(server, uA).svc.resetThisDevice(), throwsA(isA<StateError>()));
    expect(server.activeOf(uA), hasLength(1));
    final Phone a2 = Phone(server, uA);
    final KeyResetResult r = await a2.svc.resetThisDevice(password: 'pw');
    expect(server.activeOf(uA).single.deviceId, r.key.deviceId);
  });
}
