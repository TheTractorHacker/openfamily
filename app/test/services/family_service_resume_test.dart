// Coming back to the app replaces a socket that went silent, and only that.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/services/family_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Socket implements WebSocketChannel {
  final StreamController<dynamic> inbound = StreamController<dynamic>();
  bool closed = false;
  @override
  Stream<dynamic> get stream => inbound.stream;
  @override
  WebSocketSink get sink => _Sink(this);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Sink implements WebSocketSink {
  _Sink(this.s);
  final _Socket s;
  @override
  void add(dynamic data) {}
  @override
  Future<dynamic> close([int? code, String? reason]) async => s.closed = true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a silent socket is replaced on resume, a live one is kept', () async {
    // An unexpired session token, so connecting needs no request.
    FlutterSecureStorage.setMockInitialValues(<String, String>{
      'access_token': 'h.eyJleHAiOjk5OTk5OTk5OTl9.s',
      'refresh_token': 'r',
    });
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'), (_) async => null);

    final List<_Socket> sockets = <_Socket>[];
    final FamilyService svc = FamilyService(openSocket: (_, __) {
      sockets.add(_Socket());
      return sockets.last;
    });
    expect(svc.reconnectIfSilent(now: DateTime.now().add(const Duration(hours: 1))), isFalse,
        reason: 'not started: no socket to manage');
    await svc.start();
    expect(sockets, hasLength(1));

    expect(svc.reconnectIfSilent(now: DateTime.now().add(const Duration(seconds: 30))), isFalse);
    expect(sockets.single.closed, isFalse);

    expect(svc.reconnectIfSilent(now: DateTime.now().add(const Duration(seconds: 40))), isTrue);
    await pumpEventQueue();
    expect(sockets, hasLength(2));
    expect(sockets.first.closed, isTrue);
    expect(sockets.last.closed, isFalse);

    // Two at once (resume and a network change), and one while signing out.
    final DateTime later = DateTime.now().add(const Duration(seconds: 40));
    svc.reconnectIfSilent(now: later);
    svc.reconnectIfSilent(now: later);
    await pumpEventQueue();
    expect(sockets, hasLength(3), reason: 'the overtaken attempt opens nothing');
    svc.reconnectIfSilent(now: later);
    svc.dispose();
    await pumpEventQueue();
    expect(sockets, hasLength(3), reason: 'no socket after dispose');
    expect(sockets.every((_Socket s) => s.closed), isTrue);
    expect(svc.reconnectIfSilent(now: DateTime.now().add(const Duration(hours: 1))), isFalse);
  });
}
