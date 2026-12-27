import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:openfamily/models/alert.dart';
import 'package:openfamily/models/chat_message.dart';
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/emergency_contact.dart';
import 'package:openfamily/models/inbox.dart';
import 'package:openfamily/models/place.dart';
import 'package:openfamily/screens/alert_received_screen.dart';
import 'package:openfamily/screens/alert_status_screen.dart';
import 'package:openfamily/screens/alerts_history_screen.dart';
import 'package:openfamily/screens/chat_screen.dart';
import 'package:openfamily/screens/check_in_screen.dart';
import 'package:openfamily/screens/crash_countdown_screen.dart';
import 'package:openfamily/screens/crash_reports_screen.dart';
import 'package:openfamily/screens/delivery_screen.dart';
import 'package:openfamily/screens/help_alert_screen.dart';
import 'package:openfamily/screens/inbox_screen.dart';
import 'package:openfamily/screens/safety_hub_screen.dart';
import 'package:openfamily/screens/safety_screen.dart';
import 'package:openfamily/screens/self_test_screen.dart';
import 'package:openfamily/screens/sos_screen.dart';
import 'package:openfamily/services/alert_service.dart';
import 'package:openfamily/services/chat_service.dart';
import 'package:openfamily/services/contact_picker.dart';
import 'package:openfamily/services/delivery_status.dart';
import 'package:openfamily/services/diagnostics/diag_model.dart';
import 'package:openfamily/services/diagnostics/self_test.dart';
import 'package:openfamily/services/driving/crash_pending.dart';
import 'package:openfamily/services/e2ee/private_runtime.dart';
import 'package:openfamily/services/emergency_contact_service.dart';
import 'package:openfamily/services/inbox_service.dart';
import 'package:openfamily/services/offline/offline_cache.dart';
import 'package:openfamily/services/offline/offline_queue.dart';
import 'package:openfamily/services/offline/server_reachability.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';

/// The Safety and Activity screens of the mockups, drawn with the mockups' own data. Set
/// OF_SHOTS (see harness.dart); without it everything here is skipped. Times are relative to
/// now, so late in the day (`TZ=Pacific/Auckland` helps) gives the mockups' wording.

/// Ids whose person colour is the one the mockups give them.
const String _sam = 'sam7';
const String _jordan = 'jordan5';

DateTime _at(int hour, int minute, [int daysAgo = 0]) {
  final DateTime n = DateTime.now();
  return DateTime(n.year, n.month, n.day - daysAgo, hour, minute);
}

String _iso(DateTime t) => t.toUtc().toIso8601String();

class _Dialer extends EmergencyDialer {
  const _Dialer();
  @override
  bool get available => true;
  @override
  Future<bool> dial() async => true;
}

class _Alerts extends AlertService {
  const _Alerts({this.one, this.page});
  final AlertDetail? one;
  final AlertPage? page;
  @override
  Future<AlertDetail> detail(String id) async => one!;
  @override
  Future<AlertPage> list({int limit = 20, String? before}) async => page!;
}

AlertSummary _alert(String id, String type, String who, DateTime at, {String status = 'resolved'}) =>
    AlertSummary.fromJson(<String, dynamic>{
      'id': id,
      'type': type,
      'status': status,
      'user_id': <String, String>{'Sam': _sam, 'Jordan': _jordan}[who] ?? 'me',
      'sender_name': who,
      'created_at': _iso(at),
    });

class _Contacts extends EmergencyContactService {
  @override
  Future<List<EmergencyContact>> list() async => const <EmergencyContact>[
        EmergencyContact(id: '1', name: 'Grandma', phone: '(555) 555-0142'),
        EmergencyContact(id: '2', name: 'Neighbor', phone: '(555) 555-0178'),
      ];
}

class _Picker implements ContactPicker {
  @override
  Future<PickedPhoneContact?> pickPhoneContact() async =>
      const PickedPhoneContact(name: 'Grandma', phones: <String>['(555) 555-0142', '(555) 555-0163']);
}

class _Inbox implements InboxService {
  @override
  Future<List<InboxItem>> load() async => _activity();
}

List<InboxItem> _activity() {
  InboxItem checkIn(String id, String who, String name, DateTime at, String note, {bool pin = true}) => InboxItem(
        id: id,
        kind: InboxKind.checkIn,
        userId: who,
        name: name,
        at: at,
        note: note,
        lat: pin ? 1 : null,
        lon: pin ? 1 : null,
      );
  return <InboxItem>[
    InboxItem(id: 's1', kind: InboxKind.liveShare, userId: _sam, name: 'Sam', at: _at(8, 0), expiresAt: _at(18, 30)),
    InboxItem(id: 's2', kind: InboxKind.liveShare, userId: _jordan, name: 'Jordan', at: _at(8, 0), paused: true),
    checkIn('1', _jordan, 'Jordan', DateTime.now().subtract(const Duration(minutes: 12)), 'Library'),
    checkIn('2', _sam, 'Sam', _at(9, 4), 'Work'),
    checkIn('3', _jordan, 'Jordan', _at(17, 40, 1), 'Home'),
    checkIn('4', _sam, 'Sam', _at(19, 30, 3), '', pin: false),
  ];
}

ChatMessage _m(int seq, String who, String name, String body, DateTime at,
        {bool legacy = false, bool image = false, bool edited = false}) =>
    ChatMessage(
      id: 'm$seq',
      seq: seq,
      circleId: 'c1',
      senderId: who,
      senderName: name,
      body: body,
      createdAt: at,
      hasImage: image,
      legacy: legacy,
      encrypted: !legacy,
      editedAt: edited ? at : null,
    );

class _Chat implements ChatService, ChatProtection {
  _Chat(this.picture);
  final Uint8List picture;

  @override
  Future<String> myUserId() async => 'me';
  @override
  Future<ChatPage> messages(String circleId, {int? before, int? after, int limit = 50}) async => ChatPage(
        <ChatMessage>[
          _m(4, 'me', 'Alex', 'Nice view! Dinner at 6?', _at(16, 18), edited: true),
          _m(3, _jordan, 'Jordan', '', _at(16, 15), image: true),
          _m(2, _sam, 'Sam', 'Leaving work around 5', _at(15, 48)),
          _m(1, _jordan, 'Jordan', 'Who has the spare key?', _at(19, 12, 3), legacy: true),
        ],
        null,
        const <ChatReader>[
          ChatReader(userId: _jordan, name: 'Jordan', lastSeq: 4),
          ChatReader(userId: _sam, name: 'Sam', lastSeq: 4),
        ],
      );
  @override
  Future<ChatCircleInfo> info(String circleId) async => const ChatCircleInfo(encrypted: true, hasLegacyHistory: true);
  @override
  Future<Uint8List> photo(String circleId, String messageId) async => picture;
  @override
  Future<void> markRead(String circleId, {int? seq}) async {}
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

/// A 400 x 208 landscape, like the drawing in the mockup.
Future<Uint8List> _landscape() async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas c = Canvas(rec);
  c.drawRect(const Rect.fromLTWH(0, 0, 400, 208), Paint()..color = const Color(0xFF3B2F4A));
  c.drawCircle(const Offset(276, 88), 40, Paint()..color = const Color(0xFFFBBF24));
  c.drawPath(
    Path()
      ..addPolygon(const <Offset>[
        Offset(0, 160), Offset(104, 88), Offset(196, 152), Offset(280, 108), Offset(400, 176), Offset(400, 208), Offset(0, 208),
      ], true),
    Paint()..color = const Color(0xFF1C2A22),
  );
  final ui.Image image = await rec.endRecording().toImage(400, 208);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

class _Runtime implements PrivateRuntime {
  _Runtime(this.after);
  final bool after;
  @override
  Future<LocalDelivery> localDelivery(String circleId) async => LocalDelivery(
        hasKey: after,
        heldEpoch: 1,
        queued: 0,
        parked: after ? 0 : 2,
        lastSealedAt: after ? _at(9, 41) : _at(8, 12),
        lastPulledCursor: 0,
        undelivered: 0,
        undeliveredCode: '',
      );
  @override
  Future<UplinkMode> uplinkMode() async => UplinkMode.sealedOnly;
  @override
  Future<void> sealAlertPosition(String kind, double? lat, double? lon, {String? note}) async {}
  @override
  Future<List<String>> fixCircle(String circleId) async => <String>[
        'Fetched the circle key for this phone.',
        'Sealed 2 positions that were waiting for the key.',
        'Sent your last known position.',
        'Uploaded 3 updates.',
        'Received 1 update from the others.',
      ];
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

Widget _delivery(bool after) => DeliveryScreen(
      circle: const Circle(id: 'c1', name: 'Family', memberCount: 3, role: 'member', sharingEnabled: true),
      runtime: _Runtime(after),
      loader: (_) async => CircleDelivery.fromJson(<String, dynamic>{
        'circle_id': 'c1',
        'summary': 'ok',
        'members': <dynamic>[
          <String, dynamic>{'user_id': 'me', 'name': 'Alex', 'you': true, 'reason': 'ok'},
          <String, dynamic>{'user_id': _sam, 'name': 'Sam', 'reason': 'ok', 'last_item_at': _iso(_at(9, 38))},
          <String, dynamic>{'user_id': _jordan, 'name': 'Jordan', 'reason': 'quiet', 'last_item_at': _iso(_at(18, 20, 1))},
        ],
      }),
    );

class _SelfTest implements SelfTest {
  @override
  Future<SelfTestResult> keystoreRoundTrip() async => const SelfTestResult('a', 'Keystore encrypt and decrypt',
      DiagStatus.pass, 'Round trip worked. Key protection: Trusted Execution Environment (TEE).');
  @override
  Future<SelfTestResult> vaultRoundTrip() async => const SelfTestResult(
      'b', 'Secret storage (vault)', DiagStatus.pass, 'Stored, read back and deleted a test secret.');
  @override
  Future<SelfTestResult> cryptoRoundTrip() async => const SelfTestResult(
      'c', 'Private circle encryption', DiagStatus.pass, 'Encrypt, decrypt and tamper detection all behaved.');
  @override
  Future<SelfTestResult> uploadAndReadBack({bool privateOnly = false}) async => const SelfTestResult(
      'd', 'Upload a position and read it back', DiagStatus.pass,
      'Uploaded your current position and the server registered it just now.');
  @override
  Future<SelfTestResult> notifications() async => const SelfTestResult('e', 'Notifications', DiagStatus.info,
      'A local notification and a server push were sent. Check the notification shade: you should see two. '
      'If you see fewer, notifications are blocked or the push channel is not delivering.',
      needsHuman: true);
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

Future<Map<String, dynamic>> _crashes() async => <String, dynamic>{
      'enabled': true,
      'crashes': <dynamic>[
        <String, dynamic>{
          'id': '1', 'name': 'Alex', 'user_id': 'me', 'mine': true, 'status': 'possible',
          'occurred_at': _iso(DateTime(2026, 12, 26, 8, 51)), 'speed_before_mps': 18.33, 'speed_after_mps': 0.9,
        },
        <String, dynamic>{
          'id': '2', 'name': 'Jordan', 'user_id': _jordan, 'status': 'ok',
          'occurred_at': _iso(DateTime(2026, 12, 12, 17, 36)), 'speed_before_mps': 15.2, 'speed_after_mps': 0.0,
        },
        <String, dynamic>{
          'id': '3', 'name': 'Sam', 'user_id': _sam, 'status': 'false_alarm',
          'occurred_at': _iso(DateTime(2026, 11, 30, 14, 8)), 'speed_before_mps': 12.96, 'speed_after_mps': 0.45,
        },
      ],
    };

/// Taps something that a large text size may have pushed under the fold.
Future<void> press(WidgetTester t, Finder what) async {
  if (what.evaluate().isEmpty) await t.drag(find.byType(Scrollable).first, const Offset(0, -1500));
  await t.pump();
  await t.tap(what);
}

QueuedItem _queued(String kind, String path) => QueuedItem(id: 'q1', kind: kind, method: 'POST', path: path);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{'sos_intro_seen': true});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    OfflineQueue.instance = OfflineQueue(storage: MemoryQueueStorage());
    InboxStore.instance.reset();
    PrivateRuntime.override = _Runtime(true);
  });
  tearDown(() => PrivateRuntime.override = null);

  /// Every screen in the mockup's frame, then `*-light` and `*-large` for looking at the
  /// light theme and at twice the text size. `*-small` (a 360 x 740 phone) and `*-small13`
  /// (the same with text at 130%) also run without OF_SHOTS: they fail when anything overflows.
  void screen(
    String name,
    Widget Function() build, {
    double height = 844,
    bool pushed = true,
    Future<void> Function(WidgetTester)? setUp,
    Future<void> Function(WidgetTester)? before,
    void Function(WidgetTester)? check,
  }) {
    for (final (String suffix, bool dark, double scale, bool small) in <(String, bool, double, bool)>[
      ('', true, 1, false),
      ('-light', false, 1, false),
      ('-large', true, 2, false),
      ('-small', true, 1, true),
      ('-small13', true, 1.3, true),
    ]) {
      Future<void> body(WidgetTester t) async {
        await setUp?.call(t);
        await shoot(t, '$name$suffix', build(),
            width: small ? 360 : 390,
            height: small ? 740 : height,
            pushed: pushed, dark: dark, textScale: scale, before: before);
        expect(t.takeException(), isNull);
        check?.call(t);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 5));
      }

      small ? testWidgets('fits: $name$suffix', body) : shotTest('$name$suffix', body);
    }
  }

  screen(
    'Safety',
    () => Scaffold(
      body: SafetyHubScreen(
        smsConfigured: true,
        loadCrashes: () async => <String, dynamic>{'crashes': <dynamic>[]},
      ),
      bottomNavigationBar: DsTabBar(
        selectedIndex: 2,
        onSelected: (_) {},
        tabs: const <DsTab>[
          DsTab(icon: OrbIcons.pin, label: 'Map'),
          DsTab(icon: OrbIcons.car, label: 'Driving'),
          DsTab(icon: OrbIcons.shield, label: 'Safety'),
          DsTab(icon: OrbIcons.people, label: 'Circle'),
        ],
      ),
    ),
    pushed: false,
    setUp: (_) async => InboxStore.instance.items.value = <InboxItem>[
      InboxItem(
          id: '1', kind: InboxKind.checkIn, userId: _jordan, name: 'Jordan', at: _at(16, 12), note: 'Library', lat: 1, lon: 1),
    ],
  );

  screen('Sos', () => const SosScreen(smsConfigured: false, dialer: _Dialer()));
  screen('SosFailed', () => const SosScreen(smsConfigured: true, dialer: _Dialer()),
      setUp: (WidgetTester t) => t.runAsync(() => OfflineQueue.instance.enqueue(_queued(QueueKind.sos, '/alerts/sos'))));

  screen(
    'CheckIn',
    () => CheckInScreen(
      loadPlaces: () async => <Place>[
        for (final (String n, String type, double lat) in <(String, String, double)>[
          ('Home', 'home', 0.0043),
          ('Work', 'work', 0.0116),
        ])
          Place(
            id: n, name: n, icon: Place.iconForType(type), address: '', position: LatLng(lat, 0), radiusMeters: 100, type: type),
      ],
      loadPosition: () async => const LatLng(0, 0),
      send: (_) async => null,
    ),
    before: (WidgetTester t) async {
      await t.enterText(find.byType(TextField), 'Library');
      FocusManager.instance.primaryFocus?.unfocus();
    },
  );

  screen('HelpAlert', () => const HelpAlertScreen());
  screen('HelpAlert2', () => const HelpAlertScreen(), before: (WidgetTester t) async {
    ServerReachability.instance.state.value = SyncState.unreachable;
    await press(t, find.text('Send help alert'));
    for (int i = 0; i < 10; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    ServerReachability.instance.state.value = SyncState.upToDate;
  }, check: (WidgetTester t) {
    // Not under the fold on any phone or text size.
    expect(find.text('Not sent yet').hitTestable(), findsOneWidget);
    expect(find.text('For an emergency, call emergency services.').hitTestable(), findsOneWidget);
  });

  screen(
    'AlertReceived',
    () => AlertReceivedScreen(
      alert: _alert('a', 'sos', 'Sam', DateTime.now().subtract(const Duration(minutes: 3)), status: 'active'),
      dialer: const _Dialer(),
    ),
  );

  screen(
    'AlertStatus',
    () {
      Map<String, dynamic> row(String who, String channel, String state, {bool contact = false, String error = ''}) =>
          <String, dynamic>{
            if (contact) 'contact_id': who else 'recipient_user_id': who == 'Sam' ? _sam : _jordan,
            'recipient': who, 'channel': channel, 'state': state, 'error': error,
          };
      return AlertStatusScreen(
        alertId: 'a',
        kind: AlertKind.sos,
        dialer: const _Dialer(),
        pollInterval: const Duration(hours: 1),
        service: _Alerts(
          one: AlertDetail.fromJson(<String, dynamic>{
            'id': 'a', 'type': 'sos', 'status': 'active', 'user_id': 'me', 'created_at': _iso(DateTime.now()),
            'deliveries': <dynamic>[
              row('Sam', 'ws', 'acknowledged'),
              row('Sam', 'push', 'delivered'),
              row('Jordan', 'push', 'sent'),
              row('Grandma', 'sms', 'sent', contact: true),
              row('Neighbor', 'sms', 'failed', contact: true, error: 'invalid_phone'),
            ],
          }),
        ),
      );
    },
    height: 1160,
  );

  screen(
    'AlertHistory',
    () => AlertsHistoryScreen(
      selfUserId: 'me',
      service: _Alerts(
        page: AlertPage(<AlertSummary>[
          _alert('1', 'sos', 'Sam', DateTime.now().subtract(const Duration(minutes: 3)), status: 'active'),
          _alert('2', 'check_in', 'Jordan', _at(16, 12)),
          _alert('3', 'help', 'Alex', _at(11, 20)),
          _alert('4', 'bubble_left', 'Alex', _at(18, 45, 1)),
          _alert('5', 'bubble_created', 'Alex', _at(17, 10, 1)),
          _alert('6', 'check_in', 'Alex', _at(8, 58, 1)),
          _alert('7', 'check_in', 'Sam', _at(19, 30, 3)),
        ], '7'),
      ),
    ),
    height: 900,
  );

  Widget contacts({bool sms = true}) =>
      SafetyScreen(contactService: _Contacts(), contactPicker: _Picker(), smsConfigured: sms);
  screen('SafetyContacts', contacts);
  screen('SafetyContacts2', () => contacts(sms: false));
  screen('SafetySheet', contacts, before: (WidgetTester t) async => t.tap(find.text('Choose from contacts')));

  int now = 0;
  Future<void> crash(WidgetTester t, {bool sent = false}) async {
    now = 5000000;
    await CrashPendingStore.save(CrashPending.start(
        occurredAtMs: now, nowMs: now, peakG: 8, speedBeforeMps: 18, speedAfterMps: 0, lat: 1, lon: 2));
    if (sent) await CrashPendingStore.markSent(const CrashSent('id'));
    now += sent ? 40000 : 6000;
  }

  screen('CrashCountdown', () => CrashCountdownScreen(now: () => now, haptics: false, send: (_) async => const CrashSent('id')), setUp: crash);
  screen('CrashCountdown2', () => CrashCountdownScreen(now: () => now, haptics: false, send: (_) async => const CrashSent('id')),
      setUp: (WidgetTester t) => crash(t, sent: true));
  screen('CrashReports', () => const CrashReportsScreen(loader: _crashes));

  screen('Inbox', () => InboxScreen(service: _Inbox()));

  late Uint8List picture;
  Widget chat() => ChatScreen(
        circleId: 'c1',
        circleName: 'Family',
        service: _Chat(picture),
        isAdmin: true,
        incoming: const Stream<ChatMessage>.empty(),
        edits: const Stream<ChatMessage>.empty(),
        deletes: const Stream<(String, String)>.empty(),
        reads: const Stream<(String, ChatReader)>.empty(),
        reconnects: const Stream<void>.empty(),
      );
  Future<void> draw(WidgetTester t) async => picture = (await t.runAsync(_landscape))!;
  screen('Chat', chat, setUp: draw, before: (WidgetTester t) async {
    await t.enterText(find.byKey(const Key('chat-input')), 'I can pick up food');
    FocusManager.instance.primaryFocus?.unfocus();
  });
  screen('ChatSheet1', chat,
      setUp: draw, before: (WidgetTester t) async => t.longPress(find.text('Nice view! Dinner at 6?')));
  screen('ChatSheet2', chat, setUp: draw, before: (WidgetTester t) async => t.tap(find.byKey(const Key('chat-attach'))));

  screen('Delivery', () => _delivery(false));
  screen('Delivery2', () => _delivery(true),
      height: 920, before: (WidgetTester t) async {
    await press(t, find.byKey(const Key('delivery-fix')));
  });

  screen('SelfTest', () => SelfTestScreen(test: _SelfTest()),
      height: 1280, before: (WidgetTester t) async => t.tap(find.text('Run self-test')));

  // States the mockups do not draw, in the same style.
  Future<void> withContacts(WidgetTester t) => t.runAsync(() async {
        await OfflineCache.instance.write('emergency-contacts', <Object>[
          <String, dynamic>{'id': '1', 'name': 'Grandma', 'phone': '5555550142'},
        ]);
        await OfflineQueue.instance.enqueue(_queued(QueueKind.sos, '/alerts/sos'));
      });
  screen('SosFailedContacts', () => const SosScreen(smsConfigured: true, dialer: _Dialer()), setUp: withContacts);
  screen('SosSms', () => const SosScreen(smsConfigured: true, dialer: _Dialer()));
  screen('SosCountdown', () => const SosScreen(smsConfigured: true, dialer: _Dialer()),
      before: (WidgetTester t) async => t.tap(find.text('Practice SOS')));
  screen('SosConfirm', () => const SosScreen(smsConfigured: true, dialer: _Dialer()),
      before: (WidgetTester t) async => t.tap(find.byKey(const ValueKey<String>('sos-send-button'))));
  screen('SosIntro', () => const SosScreen(smsConfigured: true, dialer: _Dialer()),
      setUp: (_) async => SharedPreferences.setMockInitialValues(<String, Object>{}));
  screen('SafetyContactDialog', contacts, before: (WidgetTester t) async => t.tap(find.text('Type a name and number')));
  screen('CrashSending', () => CrashCountdownScreen(now: () => now, haptics: false, send: (_) async => throw Exception('x')),
      setUp: (WidgetTester t) async {
    await crash(t);
    now += 40000;
  });
  screen(
    'AlertReceivedResolved',
    () => AlertReceivedScreen(
      alert: _alert('a', 'help', 'Jordan', _at(8, 5)),
      dialer: const _Dialer(),
      onOpenMap: () {},
    ),
  );
}
