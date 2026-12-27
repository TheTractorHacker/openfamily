import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../api_client.dart';
import '../chat_service.dart';
import '../driving/crash_pending.dart';
import '../error_copy.dart' show DeviceNetwork;
import '../e2ee/private_runtime.dart';
import '../location_outbox.dart';
import 'offline_cache.dart';
import 'offline_queue.dart';
import 'queued_alert_outcome.dart';
import 'server_reachability.dart';

/// Glue for local-first operation: starts the reachability probe, flushes every
/// store-and-forward queue when the server is back, and keeps the "N updates
/// waiting" count current. One `start()` after sign-in; idempotent.
class OfflineSync {
  OfflineSync._();

  static StreamSubscription<List<ConnectivityResult>>? _net;
  static bool _started = false;
  static Timer? _pendingTimer;
  static Timer? _recheck;

  /// While something waits the count is read again this often: the background isolate sends too, and cannot tell us.
  static const Duration recheckEvery = Duration(seconds: 20);

  /// Wires [ServerReachability.instance] to `GET /healthz`.
  static void start() {
    if (_started) return;
    _started = true;
    final ServerReachability r = ServerReachability.instance;
    r.probe = () async {
      try {
        await ApiClient.healthz();
        return true;
      } catch (_) {
        return false;
      }
    };
    if (!r.onRecovered.contains(flushAll)) r.onRecovered.add(flushAll);
    OfflineQueue.instance.onDelivered.add(ChatEvents.handleQueueDelivered);
    QueuedAlertOutcome.attach(OfflineQueue.instance);
    OfflineQueue.instance.count.addListener(_scheduleRefresh);
    LocationOutbox.onDrained = _scheduleRefresh;
    PrivateRuntime.onFlushed = _scheduleRefresh;
    try {
      _net = Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> results) {
        final bool up = results.any((ConnectivityResult c) => c != ConnectivityResult.none);
        DeviceNetwork.online = up; // error messages say "offline" only when this is false
        r.connectivityChanged(connected: up);
        if (up) unawaited(flushAll());
      });
      unawaited(Connectivity().checkConnectivity().then((List<ConnectivityResult> results) {
        DeviceNetwork.online = results.any((ConnectivityResult c) => c != ConnectivityResult.none);
      }, onError: (Object _) {}));
    } catch (_) {
      // No connectivity plugin (tests, desktop): probing by failures still works.
    }
    unawaited(refreshPending());
  }

  static void _scheduleRefresh() {
    _pendingTimer ??= Timer(const Duration(milliseconds: 300), () {
      _pendingTimer = null;
      unawaited(refreshPending());
    });
  }

  /// Sends everything that is waiting, oldest first, SOS first. Safe to call
  /// often: each queue is single-flight and does nothing when empty.
  static Future<void> flushAll() async {
    try {
      await OfflineQueue.instance.flush();
    } catch (_) {}
    try {
      await LocationOutbox.drainAll(send: sendOutboxBatchViaApi);
    } catch (_) {}
    try {
      await PrivateRuntime.instance.flush();
    } catch (_) {}
    await refreshPending();
  }

  /// How many updates wait on this phone, all queues together.
  static Future<int> pendingCount() async {
    int n = 0;
    try {
      n += await OfflineQueue.instance.size();
    } catch (_) {}
    try {
      n += await LocationOutbox.size();
    } catch (_) {}
    try {
      n += await PrivateRuntime.instance.queue.length();
    } catch (_) {}
    return n;
  }

  static Future<void> refreshPending() async {
    final int n = await pendingCount();
    ServerReachability.instance.setPending(n);
    _recheck?.cancel();
    _recheck = _started && n > 0 ? Timer(recheckEvery, () => unawaited(refreshPending())) : null;
  }

  /// Sign-out: the snapshot and the queued updates belong to the account.
  static Future<void> clearAll() async {
    await OfflineCache.instance.clearAll();
    await OfflineQueue.instance.clear();
    try {
      // A crash waiting on screen (with where it happened) belongs to this account only.
      await CrashPendingStore.clear();
    } catch (_) {}
    try {
      await PrivateRuntime.instance.forgetAccount();
    } catch (_) {}
    try {
      (await SharedPreferences.getInstance()).remove(_ownerKey);
    } catch (_) {}
    ServerReachability.instance.setPending(0);
  }

  /// After a sign-in: what waits on this phone belongs to whoever created it. A session that only ran out is
  /// kept for the same person; a different person signing in must never inherit (or send) it.
  static Future<void> adoptAccount(String? userId) async {
    if (userId == null || userId.isEmpty) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? owner = prefs.getString(_ownerKey);
      if (owner != null && owner.isNotEmpty && owner != userId) await clearAll();
      await prefs.setString(_ownerKey, userId);
    } catch (_) {}
  }

  static const String _ownerKey = 'offline_owner_user_id';

  static Future<void> stop() async {
    await _net?.cancel();
    _net = null;
    _started = false;
    LocationOutbox.onDrained = null;
    PrivateRuntime.onFlushed = null;
    _pendingTimer?.cancel();
    _pendingTimer = null;
    _recheck?.cancel();
    _recheck = null;
  }
}
