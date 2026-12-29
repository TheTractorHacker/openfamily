// The relay already holds another item under a number this phone uses: the phone's own item goes out again under a later
// number with the same content and time.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/services/e2ee/e2ee_crypto.dart';
import 'package:openfamily/services/e2ee/e2ee_service.dart';
import 'package:openfamily/services/e2ee/e2ee_trust.dart';
import 'package:openfamily/services/e2ee/e2ee_vault.dart';
import 'package:openfamily/services/e2ee/private_channel.dart';
import 'package:openfamily/services/e2ee/private_runtime.dart';

import '../../support/fake_e2ee_server.dart';
import 'private_channel_test.dart' show FakeClock;

const String uA = '11111111-1111-4111-8111-111111111111';
const String uB = '22222222-2222-4222-8222-222222222222';
const String priv = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';

void main() {
  late FakeE2eeServer server;
  late FakeLaneChannel channel;
  late FakeClock clock;

  PrivateRuntime phone(String user) {
    final E2eeService svc =
        E2eeService(api: server.client(user), vault: MemoryVault(), trust: TrustStore(MemoryTrustKv()), userIdProvider: () async => user);
    return PrivateRuntime(service: svc, api: server.client(user), kv: MemoryKv(), clock: clock, channel: channel);
  }

  late PrivateRuntime a, b;
  late SenderIdentity me;

  setUp(() async {
    server = FakeE2eeServer();
    server.circle(priv, members: <String>[uA, uB], admin: uA);
    channel = FakeLaneChannel(server);
    clock = FakeClock(DateTime.utc(2026, 11, 6, 12));
    a = phone(uA);
    b = phone(uB);
    await a.service.registerThisDevice();
    await b.service.registerThisDevice();
    await a.service.enableCircle(priv);
    await b.service.syncCircleKeys(priv);
    final LocalIdentity id = (await a.service.identity())!;
    me = SenderIdentity(id.deviceId, id.edSeed, id.userId);
  });

  /// Puts foreign bytes under the numbers 1 to [n] of Alice's phone.
  void occupy(int n) {
    for (int i = 1; i <= n; i++) {
      channel.items.add(WireItem(
          circleId: priv, deviceId: me.deviceId, seq: i, purpose: 'fix', epoch: 1, sizeBucket: 256, ciphertext: E2ee.randomBytes(301), id: channel.items.length + 1));
    }
  }

  test('an item whose number is taken arrives under a later one, with its own time', () async {
    occupy(200);
    final DateTime at = clock.t.subtract(const Duration(minutes: 3));
    await a.queue.enqueue(await a.sealer.seal(me, priv, ChannelPurpose.checkin, <String, dynamic>{'k': 'sos', 'lat': 1.5}, at: at));
    expect(await a.flush(), 1);
    expect(await a.queue.length(), 0);
    expect(channel.items, hasLength(201));
    final WireItem sent = channel.items.last;
    expect(sent.seq, greaterThan(200));
    final ReceivedItem got = await b.receiver.process(sent);
    expect(got.body['lat'], 1.5);
    expect(got.ts, at);
    expect(got.userId, uA);
  });

  test('the same bytes again are a plain duplicate, not sent twice', () async {
    final WireItem w = await a.sealer.seal(me, priv, ChannelPurpose.checkin, <String, dynamic>{'k': 'ok'});
    await channel.postBatch(priv, me.deviceId, <WireItem>[w]);
    await a.queue.enqueue(w);
    expect(await a.flush(), 1);
    expect(channel.items, hasLength(1));
    expect(await a.queue.length(), 0);
  });

  test('an older server that calls it a duplicate behaves as before', () async {
    channel.conflicts = false;
    occupy(1);
    await a.queue.enqueue(await a.sealer.seal(me, priv, ChannelPurpose.checkin, <String, dynamic>{'k': 'ok'}));
    expect(await a.flush(), 1);
    expect(await a.queue.length(), 0);
    expect(channel.items, hasLength(1));
  });

  test('an item that cannot be opened now stays queued', () async {
    occupy(1);
    final WireItem w = await a.sealer.seal(me, priv, ChannelPurpose.checkin, <String, dynamic>{'k': 'ok'});
    await a.queue.enqueue(w);
    await a.queue.flush(channel, deviceFor: (_) => me.deviceId, onConflict: (WireItem _) async => throw StateError('locked'));
    expect(await a.queue.length(), 1);
    final Uint8List kept = (await a.queue.peek()).single.ciphertext;
    expect(E2ee.constEq(kept, w.ciphertext), isTrue);
  });
}
