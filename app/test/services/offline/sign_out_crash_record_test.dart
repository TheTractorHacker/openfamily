import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/services/circle_service.dart';
import 'package:openfamily/services/driving/crash_pending.dart';
import 'package:openfamily/services/e2ee/e2ee_vault.dart';
import 'package:openfamily/services/offline/offline_cache.dart';
import 'package:openfamily/services/offline/offline_queue.dart';
import 'package:openfamily/services/offline/offline_sync.dart';
import 'package:openfamily/widgets/invite_circle_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OneCircle implements CircleService {
  @override
  Future<List<Circle>> listCircles() async => const <Circle>[
        Circle(id: 'c2', name: 'Friends', role: 'admin', sharingEnabled: true, memberCount: 1),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('signing out forgets a crash record and where it happened', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    OfflineCache.instance = OfflineCache(vault: MemoryVault());
    OfflineQueue.instance = OfflineQueue(storage: MemoryQueueStorage());
    await CrashPendingStore.save(CrashPending.start(
      occurredAtMs: 1000,
      nowMs: 1000,
      peakG: 4,
      speedBeforeMps: 20,
      speedAfterMps: 0,
      lat: 1,
      lon: 2,
    ));
    expect(await CrashPendingStore.load(), isNotNull);

    await OfflineSync.clearAll();

    expect(await CrashPendingStore.load(), isNull);
  });

  testWidgets('a code named for the main circle is never made for another one', (WidgetTester t) async {
    late BuildContext context;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (BuildContext c) {
      context = c;
      return const SizedBox();
    })));
    await expectLater(
      chooseInviteCircle(context, service: _OneCircle(), primary: true),
      throwsA(isA<CircleException>()),
    );
  });
}
