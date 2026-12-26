import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:background_locator_2/background_locator.dart';
import 'package:background_locator_2/location_dto.dart';
import 'package:background_locator_2/settings/android_settings.dart';
import 'package:background_locator_2/settings/locator_settings.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:geolocator/geolocator.dart'
    hide AndroidSettings, LocationAccuracy;
import 'package:geolocator/geolocator.dart' as geo show LocationAccuracy;
import 'package:http/http.dart' as http;

import 'background_credential_store.dart';
import 'battery_report.dart';
import 'fix_quality.dart';
import 'ios_location_profile.dart';
import 'live_boost.dart';
import 'tracking_cadence.dart';
import 'diagnostics/tracking_health.dart' show TrackCounter;
import 'diagnostics/tracking_journal.dart';
import 'diagnostics/tracking_stats.dart';
import 'direct_push_service.dart';
import 'e2ee/private_runtime.dart';
import 'driving/driving_background.dart';
import 'location_outbox.dart';
import 'send_policy.dart';

/// Background location reporting: keeps the device's GPS position flowing to
/// the backend (`POST /locations`) even when the app is backgrounded or killed.
///
/// `background_locator_2` runs [onLocationUpdate] in a **separate background
/// isolate**, so it cannot touch the foreground app's [ApiClient] object. It
/// instead reads the API base URL, device id and ingest key from
/// [BackgroundCredentialStore] (secure storage) and talks to the backend directly via `dart:http`.
///
/// Authentication — the **device ingest key** only
/// (`X-Device-Key: <device_id>.<key>` header): a write-only, device-scoped
/// credential issued at registration and accepted by `POST /locations`,
/// `POST /locations/batch`, and `POST /devices/heartbeat`. It never expires,
/// so background reporting does not depend on the account session.
///
/// This isolate authenticates with the device ingest key ONLY (MOB-002). It
/// never reads or writes the access or refresh token and never calls
/// `/auth/refresh`. If the key is missing or rejected (401/403) reporting
/// pauses (fixes are queued) until the app is opened and provisions a new key
/// via `DeviceService.ensureIngestKey`.
///
/// Offline behavior: a fix that cannot be delivered is **queued** in the
/// [LocationOutbox] (store-and-forward) and delivered via `POST
/// /locations/batch` when a later report succeeds — hours later the family's
/// history shows the track through the dead zone instead of a hole. The
/// callbacks are deliberately non-throwing: any failure (missing credentials,
/// network error, stale `ts`, non-monotonic ordering) is captured or skipped
/// without ever surfacing an exception.

/// How long to wait for a single HTTP request before giving up.
const Duration _httpTimeout = Duration(seconds: 15);

/// Longest a heartbeat tick waits for the parked-fix drain.
const Duration _drainTimeout = Duration(seconds: 20);

/// Top-level liveness callback, invoked by the plugin's native alarm (roughly
/// every 10 minutes) even when no location fixes are produced — the device
/// stationary, GPS deferred by the OS power manager, etc. POSTs a bare
/// heartbeat so the family's "last seen" stays fresh without a location row.
@pragma('vm:entry-point')
Future<void> onHeartbeatTick() async {
  _enterBackground();
  try {
    // Keep this isolate's direct-push connection (alerts without ntfy) alive.
    DirectPushService.ensureRunningInBackground();
    _initCadence();
    // No fixes may have arrived (stationary / deferred GPS): let expired
    // boosts and stale drive state fall back to the slow profile.
    unawaited(_applyProfile(_cadence.profile(DateTime.now().toUtc())));
    final _BackgroundCredentials? credentials = await _readCredentials();
    if (credentials == null) {
      _resetPolicyState();
      _stats.count(TrackCounter.credFail);
      _stats.noteError('heartbeat_credentials', const _NoCredentials());
      await _stats.flush();
      return;
    }

    final int? batteryPct = await _readBattery();
    final bool? charging = batteryPct == null ? null : await readCharging();
    final Map<String, dynamic> body = <String, dynamic>{
      'device_id': credentials.deviceId,
    };
    addBatteryFields(body, batteryPct, charging);

    bool ok = false;
    try {
      ok = await _report(credentials, '/devices/heartbeat', body);
    } catch (e) {
      // No connection or a timeout: the exception TYPE only (its text may name the host).
      _stats.noteError('heartbeat_post', e);
    }
    _stats.count(ok ? TrackCounter.heartbeatOk : TrackCounter.heartbeatFail);
    // Fixes parked because this isolate could not read its key are sealed as soon as it can (the foreground may
    // have repaired the vault since): the identity is read again on every tick, never remembered as failed. This
    // does not need the network, but it runs AFTER the heartbeat so that a stuck platform call can never keep the
    // "last seen" heartbeat from going out.
    await _drainParkedOnTick(credentials);
    await _probePositionIfQuiet();
    await _heartbeatSend(credentials);
    if (!ok) {
      await _stats.flush();
      return;
    }
    // The server answers again: deliver what queued up while it did not, so
    // a backlog never waits for the next moving fix or for the app to open.
    await LocationOutbox.drain(
      send: (List<Map<String, dynamic>> batch) =>
          _sendLocationBatch(credentials, batch),
    );
    // Private circles: upload sealed fixes still in the queue (and seal the
    // parked ones whose key has arrived) from the background too. The runtime
    // is created here if no fix has reached this isolate yet: a fresh isolate
    // (after a restart or a sign-in) on a phone lying still used to leave the
    // queue untouched until the first accepted fix, however long that took.
    final PrivateRuntime rt = _runtimeFor(credentials);
    if ((await rt.privateCircles()).isNotEmpty) await rt.flush();
    await _stats.flush();
  } catch (e) {
    // Never throw from the background callback; but say what happened (the exception TYPE only).
    _stats.noteError('heartbeat', e);
    unawaited(_stats.flush());
  }
}

/// When this tick finds no fix received for a few minutes (doze deferred the
/// stream), asks for a one-shot position and feeds it through [onLocationUpdate],
/// i.e. the same quality filter and send policy as a streamed fix. Android only;
/// bounded in time; never throws.
Future<void> _probePositionIfQuiet() async {
  try {
    final DateTime now = DateTime.now().toUtc();
    if (!shouldProbePosition(
        now: now, lastFixAt: _lastFixReceivedAt, isAndroid: Platform.isAndroid)) {
      return;
    }
    final Position p = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: geo.LocationAccuracy.medium,
        timeLimit: _probeTimeout,
      ),
    ).timeout(_probeTimeout + const Duration(seconds: 5));
    await onLocationUpdate(LocationDto.fromJson(probeFixJson(
      latitude: p.latitude,
      longitude: p.longitude,
      accuracy: p.accuracy,
      altitude: p.altitude,
      speed: p.speed,
      speedAccuracy: p.speedAccuracy,
      heading: p.heading,
      time: p.timestamp,
      isMocked: p.isMocked,
    )));
  } catch (e) {
    // No fix in time, no permission, plugin missing: the next tick tries again.
    _stats.noteError('heartbeat_probe', e);
  }
}

const Duration _probeTimeout = Duration(seconds: 20);

/// When this isolate last received a fix (stream or probe).
DateTime? _lastFixReceivedAt;

/// Heartbeat-driven flush of aged held points, or a refresh of the freshest
/// cached fix when nothing was sent for a while. Never throws.
Future<void> _heartbeatSend(_BackgroundCredentials credentials) async {
  try {
    if (_posting) return;
    final DateTime now = DateTime.now().toUtc();
    final HeartbeatAction a = heartbeatAction(
      now: now,
      lastSentAt: _lastSentAt,
      heldOldestAt: _heldOldestAt,
      cachedFix: _fixOfBody(_lastFixBody),
      lastSentTs: _lastSentTs,
    );
    if (a == HeartbeatAction.flushHeld) {
      await _flushHeldNow();
    } else if (a == HeartbeatAction.refreshFreshest) {
      final Map<String, dynamic>? b = _lastFixBody;
      if (b == null) return;
      // Whatever is held is older than the cached fix: ship it with it.
      final List<Map<String, dynamic>> pts =
          List<Map<String, dynamic>>.of(_held);
      _clearHeld();
      pts.removeWhere((Map<String, dynamic> p) => identical(p, b));
      await _flushHeldAndSend(credentials, pts, b);
    }
  } catch (e) {
    _stats.noteError('heartbeat_send', e);
  }
}

/// The type recorded when a callback had no credentials to use.
class _NoCredentials implements Exception {
  const _NoCredentials();
}

TrackingStats get _stats => TrackingStats.instance;

bool _isolateNoted = false;

/// First thing of every background entry point: this isolate writes the "bg" journal and counters, and its start
/// (a new isolate means the process or the engine was recreated) is noted once.
void _enterBackground() {
  TrackingJournal.markBackground();
  if (_isolateNoted) return;
  _isolateNoted = true;
  TrackingJournal.instance.record('bg_isolate_started');
}

/// Seals the parked fixes of Private circles when this isolate can read its identity now. Never throws.
///
/// Skipped while the app is open: the foreground isolate drains the parked fixes itself, and the two isolates share
/// the parked queue and the sequence counter without a cross-isolate lock (the same fix could be sealed twice, or two
/// items could take the same sequence number and the relay would drop one). Bounded in time: a platform call that
/// never answers must not hold this callback.
Future<void> _drainParkedOnTick(_BackgroundCredentials credentials) async {
  try {
    if (await _foregroundReporterAlive(DateTime.now().toUtc())) return;
    final PrivateRuntime rt = _runtimeFor(credentials);
    if ((await rt.privateCircles()).isEmpty) return;
    await rt.backgroundDrainTick().timeout(_drainTimeout);
  } catch (e) {
    _stats.noteError('background_drain', e);
  }
}

// --- adaptive cadence state (per isolate) ---------------------------------

/// Policy for this (background) isolate. Fed by the fixes it receives.
final TrackingCadence _cadence = TrackingCadence()..setBackground(true);
final ProfileApplier _applier = ProfileApplier(_cadence.config);
final FixQualityFilter _fixFilter = FixQualityFilter();
bool _cadenceInitialized = false;

bool _posting = false;

// Send policy state (this isolate only, memory only: held points are lost if
// the isolate dies, at most ~45 s of walking history). The newest fix may be held
// too, so a one-shot timer (_holdTimer) flushes it without waiting for a later fix.
final List<Map<String, dynamic>> _held = <Map<String, dynamic>>[];
DateTime? _heldOldestAt;
({double lat, double lon})? _lastSentPos;
DateTime? _lastSentAt;
SendTier? _lastTier;
Map<String, dynamic>? _lastFixBody;

/// Drops held points without any network call (sharing off, credentials lost, isolate stop).
void _clearHeld() {
  _held.clear();
  _heldOldestAt = null;
  _holdTimer?.cancel();
  _holdTimer = null;
}

Timer? _holdTimer;
String? _stateDeviceId;

/// Full reset of the policy state (credentials lost or changed): nothing of a previous identity may be re-sent
/// or compared against.
void _resetPolicyState() {
  _clearHeld();
  _lastFixBody = null;
  _lastSentAt = null;
  _lastSentPos = null;
  _lastTier = null;
  _lastSentTs = null;
  _stateDeviceId = null;
}

/// Drops state built under another device identity.
void _bindPolicyState(String deviceId) {
  if (_stateDeviceId != null && _stateDeviceId != deviceId) _resetPolicyState();
  _stateDeviceId = deviceId;
}

void _noteSent(Map<String, dynamic> body) {
  _lastSentAt = DateTime.now().toUtc();
  final Object? la = body['lat'];
  final Object? lo = body['lon'];
  if (la is num && lo is num) {
    _lastSentPos = (lat: la.toDouble(), lon: lo.toDouble());
  }
}

SendTier _sendTierOf(CadenceTier t) {
  switch (t) {
    case CadenceTier.idle:
    case CadenceTier.stationary:
      return SendTier.stillIdle;
    case CadenceTier.walking:
      return SendTier.walking;
    case CadenceTier.driving:
    case CadenceTier.boosted:
    case CadenceTier.sos:
      return SendTier.fast;
  }
}

SendFix? _fixOfBody(Map<String, dynamic>? b) {
  if (b == null) return null;
  final DateTime? ts = DateTime.tryParse('${b['ts']}')?.toUtc();
  final Object? la = b['lat'];
  final Object? lo = b['lon'];
  if (ts == null || la is! num || lo is! num) return null;
  return SendFix(lat: la.toDouble(), lon: lo.toDouble(), ts: ts);
}

/// Sends [held] (batch) and then [freshest] (single) through the policy flush.
Future<void> _flushHeldAndSend(
  _BackgroundCredentials credentials,
  List<Map<String, dynamic>> held,
  Map<String, dynamic> freshest,
) async {
  bool live = false;
  bool stored = false;
  _posting = true;
  try {
    _lastPostAt = DateTime.now().toUtc();
    final FlushResult r = await flushHeld(
      held: held,
      freshest: freshest,
      chunkSize: const SendPolicyConfig().batchChunk,
      sendBatch: (List<Map<String, dynamic>> chunk) =>
          _sendLocationBatch(credentials, chunk),
      sendSingle: (Map<String, dynamic> b) async {
        final _PostResult pr = await _postLocation(credentials, b);
        live = pr.live;
        stored = pr.ok;
        if (pr.ok) return SingleOutcome.ok;
        // 400 not newer: the server already has it. 409: refused for good (all circles private now), so it is
        // dropped, not spilled, and the cached copy goes.
        if (pr.refused) _lastFixBody = null;
        if (pr.notNewer || pr.refused) return SingleOutcome.notNewer;
        return SingleOutcome.failed;
      },
      spill: (List<Map<String, dynamic>> pts) async {
        for (final Map<String, dynamic> p in pts) {
          _stats.count(TrackCounter.parked);
          await LocationOutbox.enqueue(p);
        }
      },
    );
    if (r.singleSent) {
      if (stored) _stats.count(TrackCounter.posted);
      _noteSent(freshest);
      final DateTime? ts = DateTime.tryParse('${freshest['ts']}')?.toUtc();
      if (ts != null) _lastSentTs = ts;
      if (live) {
        final DateTime n = DateTime.now().toUtc();
        _cadence.startBoost(_cadence.config.liveFlagBoost, n);
        unawaited(_applyProfile(_cadence.profile(n)));
      }
    }
  } finally {
    _posting = false;
  }
  final Map<String, dynamic>? pending = _pendingBody;
  _pendingBody = null;
  if (pending != null) await _sendAndDrain(credentials, pending);
}

/// Flushes every held point at once (a watcher appeared, heartbeat, ...). The
/// newest held point is the "freshest" single. Never throws.
Future<void> _flushHeldNow() async {
  try {
    if (_held.isEmpty || _posting) return;
    final _BackgroundCredentials? c = await _readCredentials();
    if (c == null) {
      _resetPolicyState();
      return;
    }
    if (_held.isEmpty || _posting) return;
    final List<Map<String, dynamic>> pts =
        List<Map<String, dynamic>>.of(_held);
    _clearHeld();
    final Map<String, dynamic> freshest = pts.removeLast();
    await _flushHeldAndSend(c, pts, freshest);
  } catch (e) {
    _stats.noteError('flush_held', e);
  }
}
Map<String, dynamic>? _pendingBody;
DateTime? _lastPostAt;
DateTime? _lastSentTs;
DateTime? _lastDrainAt;
DateTime? _batteryReadAt;
int? _batteryCache;
bool? _chargingCache; // null: unknown
DateTime? _boostReadAt;
DateTime? _presenceReadAt;
bool _presenceCache = false;

/// Minimum spacing of outbox drains while posts keep succeeding (at 1 Hz a
/// drain per post would hammer shared_preferences).
const Duration _drainEvery = Duration(seconds: 10);

void _initCadence() {
  if (_cadenceInitialized) return;
  _cadenceInitialized = true;
  // The service is registered with the stationary profile; record it as the
  // applied one so the first fix does not needlessly re-request updates.
  final DateTime now = DateTime.now().toUtc();
  _applier.markApplied(
    _cadence.profile(now),
    now.subtract(_cadence.config.minApplyGap),
  );
  LiveBoost.register(_cadence, onBoost: () {
    unawaited(_applyProfile(_cadence.profile(DateTime.now().toUtc())));
    unawaited(_flushHeldNow()); // a new watcher: no waiting for held points
  });
}

/// Pushes [profile] to the native location request if it changed (debounced
/// by [ProfileApplier]). Prefers the in-place native update; falls back to a
/// full re-registration on Android builds without it. iOS gets the same call
/// with the mapped Core Location request ([iosRequestFor]). Never throws.
Future<void> _applyProfile(CadenceProfile profile) async {
  try {
    final DateTime now = DateTime.now().toUtc();
    final CadenceProfile? next = _applier.next(profile, now);
    if (next == null) return;
    _applier.markApplied(next, now);
    final int ms = next.gpsInterval.inMilliseconds;
    final bool ok = await BackgroundLocator.updateLocationRequest(
      intervalMs: ms <= 0 ? 1000 : ms,
      distanceFilter: next.distanceFilterM,
      highAccuracy: next.highAccuracy,
      ios: iosRequestFor(next),
    );
    if (!ok && Platform.isAndroid) {
      await BackgroundLocationService._register(next);
    }
  } catch (e) {
    // Never throw from the background callback; but say what happened (the exception TYPE only).
    _stats.noteError('apply_profile', e);
  }
}

Future<void> _refreshBatteryIfStale(DateTime now) async {
  final DateTime? at = _batteryReadAt;
  if (at != null && now.difference(at) < const Duration(seconds: 30)) return;
  _batteryReadAt = now;
  _batteryCache = await _readBattery();
  _chargingCache = await readCharging();
  _cadence.setBattery(_batteryCache, charging: _chargingCache == true);
}

/// Picks up a boost persisted by the other isolate (e.g. the direct-push
/// command landed in the UI isolate).
Future<void> _refreshPersistedBoost(DateTime now) async {
  final DateTime? at = _boostReadAt;
  if (at != null && now.difference(at) < const Duration(seconds: 5)) return;
  _boostReadAt = now;
  final DateTime? until = await LiveBoost.readActive(now);
  if (until != null) {
    _cadence.startBoost(until.difference(now), now);
    if (_held.isNotEmpty) unawaited(_flushHeldNow());
  }
}

Future<bool> _foregroundReporterAlive(DateTime now) async {
  final DateTime? at = _presenceReadAt;
  if (at != null && now.difference(at) < const Duration(seconds: 3)) {
    return _presenceCache;
  }
  _presenceReadAt = now;
  _presenceCache = await ForegroundPresence.isFresh(now);
  return _presenceCache;
}

/// Top-level location callback, invoked by the plugin in the background isolate.
///
/// Must be top-level (or a static method) and annotated `@pragma('vm:entry-point')`
/// so the plugin can look it up by callback handle across isolates.
@pragma('vm:entry-point')
Future<void> onLocationUpdate(LocationDto location) async {
  _enterBackground();
  try {
    // Skip spoofed locations (Android mock-location detection).
    if (location.isMocked) return;
    _lastFixReceivedAt = DateTime.now().toUtc();
    _stats.count(TrackCounter.received);
    DirectPushService.ensureRunningInBackground();
    _initCadence();

    // Arms the on-device driving detection (opt-in, no-op unless enabled).
    // A fix with no speed (negative) is not fed as "stopped".
    if (location.speed >= 0) {
      unawaited(DrivingBackground.onLocationFix(
        speedMps: location.speed,
        lat: location.latitude,
        lon: location.longitude,
      ));
    }

    final DateTime now = DateTime.now().toUtc();
    await _refreshBatteryIfStale(now);
    await _refreshPersistedBoost(now);
    if (!_iosGate(location, now)) {
      _stats.count(TrackCounter.dropped);
      return;
    }

    final DateTime fixTs = DateTime.fromMillisecondsSinceEpoch(
      location.time.toInt(),
      isUtc: true,
    );
    final FixVerdict verdict = _fixFilter.check(
      ts: fixTs,
      lat: location.latitude,
      lon: location.longitude,
      accuracyM: location.accuracy,
      speedMps: location.speed,
      lastSentTs: _lastSentTs,
    );
    if (verdict != FixVerdict.ok) {
      _stats.count(TrackCounter.dropped);
      return;
    }

    _cadence.onFix(
      now: now,
      speedMps: location.speed,
      motionState: location.motionState,
      lat: location.latitude,
      lon: location.longitude,
    );
    final CadenceProfile profile = _cadence.profile(now);
    unawaited(_applyProfile(profile));

    // Post gate: the profile's minimum spacing, and no doubled traffic while
    // the foreground reporter is alive and running a fast profile.
    final DateTime? lastPost = _lastPostAt;
    if (lastPost != null && now.difference(lastPost) < profile.minPostInterval) {
      _stats.count(TrackCounter.dropped);
      return;
    }
    if (profile.isFast && await _foregroundReporterAlive(now)) {
      _stats.count(TrackCounter.dropped);
      return;
    }

    final _BackgroundCredentials? credentials = await _readCredentials();
    if (credentials == null) {
      _resetPolicyState();
      _stats.count(TrackCounter.credFail);
      _stats.noteError('location_credentials', const _NoCredentials());
      return;
    }

    _bindPolicyState(credentials.deviceId);
    final Map<String, dynamic> body =
        _buildBody(location, credentials.deviceId, _batteryCache,
            charging: _chargingCache);

    // Private circles: seal a copy for each of them; send the plaintext report
    // only when a standard circle exists (returns true when no circle is private).
    if (!await _routePrivate(credentials, body)) {
      _lastPostAt = now;
      _lastSentTs = fixTs;
      return;
    }

    // Send policy: hold (walking, nobody watching), suppress (still inside the
    // server's dedupe envelope) or send now.
    final SendTier sendTier = _sendTierOf(profile.tier);
    final SendDecision decision = SendPolicy.decide(SendInput(
      tier: sendTier,
      liveBoostActive: _cadence.isBoosted(now),
      fgPresenceFresh: await _foregroundReporterAlive(now),
      source: '${body['source']}',
      now: now,
      lastSentAt: _lastSentAt,
      lastSentPos: _lastSentPos,
      lastTier: _lastTier,
      fix: SendFix(
        lat: location.latitude,
        lon: location.longitude,
        ts: fixTs,
        speed: location.speed,
        accuracy: location.accuracy,
      ),
      heldOldestAt: _heldOldestAt,
      heldCount: _held.length,
    ));
    _lastTier = sendTier;
    _lastFixBody = body;
    if (decision.action == SendAction.suppress) {
      _lastPostAt = now;
      return;
    }
    if (decision.action == SendAction.hold) {
      _lastPostAt = now;
      _heldOldestAt ??= now;
      _held.add(body);
      _holdTimer ??= Timer(const SendPolicyConfig().holdMaxAge, () {
        _holdTimer = null;
        unawaited(_flushHeldNow());
      });
      return;
    }
    if (decision.flushHeldFirst && _held.isNotEmpty && !_posting) {
      final List<Map<String, dynamic>> pts =
          List<Map<String, dynamic>>.of(_held);
      _clearHeld();
      await _flushHeldAndSend(credentials, pts, body);
      return;
    }

    // One request at a time: keep only the newest pending fix; the one it
    // replaces goes to the outbox and ships through the batch path.
    if (_posting) {
      final Map<String, dynamic>? replaced = _pendingBody;
      _pendingBody = body;
      if (replaced != null) {
        _stats.count(TrackCounter.parked);
        await LocationOutbox.enqueue(replaced);
      }
      return;
    }
    await _sendAndDrain(credentials, body);
  } catch (e) {
    // Never throw from the background callback; but say what happened (the exception TYPE only).
    _stats.noteError('location_callback', e);
  }
}

/// iOS still-mode handling before the quality filter. Returns false when the
/// fix must not be reported. A native reset (registration, relaunch, region
/// exit) means the native request is no longer the one last applied, and the
/// phone probably moved: forget both, then re-apply the current profile.
bool _iosGate(LocationDto location, DateTime now) {
  final bool stillActive = _applier.applied?.tier == CadenceTier.idle;
  final bool reset = location.nativeReset;
  if (reset) _applier.reset();
  IosFixDecision decision = IosFixDecision.accept;
  if (Platform.isIOS) {
    decision = iosFixDecision(
      stillRequestActive: stillActive,
      nativeReset: reset,
      accuracyM: location.accuracy,
      distanceFromAnchorM:
          _cadence.distanceFromIdleAnchor(location.latitude, location.longitude),
    );
  }
  if (reset || decision == IosFixDecision.dropAndWake) _cadence.onWake(now);
  if (decision == IosFixDecision.accept) return true;
  unawaited(_applyProfile(_cadence.profile(now)));
  return false;
}

PrivateRuntime? _privateRuntime;

/// This isolate's Private runtime (one for its whole life). Its uploads read
/// the CURRENT ingest key before every request: a sign-in that registered the
/// device again voided the key this isolate started with.
PrivateRuntime _runtimeFor(_BackgroundCredentials c) =>
    _privateRuntime ??= PrivateRuntime.background(
      apiBaseUrl: c.apiBaseUrl,
      headers: _ingestHeaders(c),
      freshCredentials: () async {
        final _BackgroundCredentials? now = await _readCredentials();
        return now == null
            ? null
            : (apiBaseUrl: now.apiBaseUrl, headers: _ingestHeaders(now));
      },
    );

/// Never throws. On failure the fix is withheld (NOT sent in plaintext) when the user has a Private circle or that
/// cannot be told; a user with no private circle keeps reporting, so a hiccup in the private layer never stops
/// ordinary tracking.
Future<bool> _routePrivate(_BackgroundCredentials c, Map<String, dynamic> body) async {
  final PrivateRuntime rt = _runtimeFor(c);
  try {
    return await rt.routeFix(body);
  } catch (e) {
    _stats.noteError('route_private', e);
    try {
      if (!(await rt.privateCircles()).isNotEmpty) return true;
    } catch (_) {/* cannot tell: fail closed */}
    return false;
  }
}

Future<void> _sendAndDrain(
  _BackgroundCredentials credentials,
  Map<String, dynamic> first,
) async {
  Map<String, dynamic>? body = first;
  _posting = true;
  try {
    while (body != null) {
      _lastPostAt = DateTime.now().toUtc();
      final _PostResult r = await _postLocation(credentials, body);
      if (r.ok) {
        _stats.count(TrackCounter.posted);
        final DateTime? ts = DateTime.tryParse('${body['ts']}')?.toUtc();
        if (ts != null) _lastSentTs = ts;
        _noteSent(body);
        if (r.live) {
          final DateTime n = DateTime.now().toUtc();
          _cadence.startBoost(_cadence.config.liveFlagBoost, n);
          unawaited(_applyProfile(_cadence.profile(n)));
        }
        final DateTime n = DateTime.now().toUtc();
        final DateTime? lastDrain = _lastDrainAt;
        if (lastDrain == null || n.difference(lastDrain) >= _drainEvery) {
          _lastDrainAt = n;
          // Bounded so one tick does not flood the radio.
          await LocationOutbox.drain(
            send: (List<Map<String, dynamic>> batch) =>
                _sendLocationBatch(credentials, batch),
          );
        }
      } else {
        // Offline (or auth hiccup): park the fix for backfill.
        _stats.count(TrackCounter.parked);
        await LocationOutbox.enqueue(body);
      }
      body = _pendingBody;
      _pendingBody = null;
    }
  } finally {
    _posting = false;
  }
}

class _PostResult {
  const _PostResult(this.ok, this.live, {this.notNewer = false, this.refused = false});
  final bool ok;
  final bool live;

  /// The server refused with 400 "ts is not newer": the point is already covered.
  final bool notNewer;

  /// 409: the server refuses plaintext for this user (every circle is private).
  final bool refused;
}

/// POSTs one location; reports success and the server's `"live": true` hint.
Future<_PostResult> _postLocation(
  _BackgroundCredentials credentials,
  Map<String, dynamic> body,
) async {
  try {
    final http.Response response = await _post(
      credentials.apiBaseUrl,
      _ingestHeaders(credentials),
      '/locations',
      body,
    );
    final bool ok = response.statusCode == 201 || response.statusCode == 200;
    _noteStatus(response.statusCode, 'post_location');
    final bool notNewer =
        response.statusCode == 400 && response.body.contains('not newer');
    return _PostResult(ok, ok && LiveBoost.responseIsLive(response.body),
        notNewer: notNewer, refused: response.statusCode == 409);
  } catch (e) {
    _stats.noteError('post_location', e);
    return const _PostResult(false, false);
  }
}

/// The credentials the background isolate can see (secure storage).
class _BackgroundCredentials {
  const _BackgroundCredentials({
    required this.apiBaseUrl,
    required this.deviceId,
    required this.ingestKey,
  });

  final String apiBaseUrl;
  final String deviceId;
  final String ingestKey;
}

bool _migrated = false;

/// Reads the credential set; requires base URL, device id and ingest key.
Future<_BackgroundCredentials?> _readCredentials() async {
  if (!_migrated) {
    _migrated = true;
    // Moves a pre-update plaintext ingest key into secure storage and deletes
    // the legacy prefs entries, in case this isolate runs before the app UI.
    await BackgroundCredentialStore.migrateLegacyPrefs();
  }
  final String? apiBaseUrl = await BackgroundCredentialStore.readApiBaseUrl();
  final String? deviceId = await BackgroundCredentialStore.readDeviceId();
  final String? ingestKey = await BackgroundCredentialStore.readIngestKey();
  if (apiBaseUrl == null ||
      apiBaseUrl.isEmpty ||
      deviceId == null ||
      deviceId.isEmpty ||
      ingestKey == null ||
      ingestKey.isEmpty) {
    return null;
  }
  return _BackgroundCredentials(
    apiBaseUrl: apiBaseUrl,
    deviceId: deviceId,
    ingestKey: ingestKey,
  );
}

/// Delivers one report (location or heartbeat) with the ingest key.
///
/// Returns true only when the backend accepted the report (2xx). Any other
/// outcome (network failure, stale `ts` 400, key rejected) returns false so
/// [onLocationUpdate] can queue the fix for backfill.
Future<bool> _report(
  _BackgroundCredentials credentials,
  String path,
  Map<String, dynamic> body,
) async {
  final http.Response response = await _post(
    credentials.apiBaseUrl,
    _ingestHeaders(credentials),
    path,
    body,
  );
  // 201 = stored; 200 = stationary-deduped (the server refreshed liveness
  // and skipped the locations row); 204 = heartbeat ack.
  // A heartbeat is not a location upload: it must not move "last upload ok" (only a refused key is noted).
  _noteStatus(response.statusCode, 'report', upload: false);
  return response.statusCode == 201 ||
      response.statusCode == 200 ||
      response.statusCode == 204;
}

/// Sends one drained outbox batch to `POST /locations/batch` with the ingest
/// key. Returns true only on 2xx (the endpoint is idempotent for retries).
Future<bool> _sendLocationBatch(
  _BackgroundCredentials credentials,
  List<Map<String, dynamic>> points,
) async {
  if (points.isEmpty) return true; // Nothing to send.
  final http.Response response;
  try {
    response = await _post(
      credentials.apiBaseUrl,
      _ingestHeaders(credentials),
      '/locations/batch',
      LocationOutbox.batchBody(points),
    );
  } catch (e) {
    _stats.noteError('post_batch', e);
    rethrow; // the outbox keeps the points, as before
  }
  _noteStatus(response.statusCode, 'post_batch');
  if (response.statusCode >= 200 && response.statusCode < 300) return true;
  final int c = response.statusCode;
  // A 4xx the server will never accept strikes the points; everything else
  // (offline, 5xx, 401, 408, 429) keeps them without a strike.
  if (c >= 400 && c < 500 && c != 401 && c != 408 && c != 429) throw const OutboxRejected();
  return false;
}

/// What an answer from the server means for the counters: 2xx of a location upload is "the last upload that worked"
/// (a heartbeat answer is not, see [_report]), a refusal of the
/// ingest key (401/403) is a credential failure.
void _noteStatus(int code, String where, {bool upload = true}) {
  if (code >= 200 && code < 300) {
    _keyRefusalNoted = false;
    if (!upload) return;
    _stats.noteUploadOk();
  } else if (code == 401 || code == 403) {
    _stats.count(TrackCounter.credFail);
    _stats.noteError('$where:$code', const _HttpStatus());
    if (code == 401 && !_keyRefusalNoted) {
      _keyRefusalNoted = true;
      unawaited(BackgroundCredentialStore.markIngestKeyDoubtful());
    }
  }
}

/// The refusal of the current key was already written down (once is enough until a request works again).
bool _keyRefusalNoted = false;

/// The "type" recorded for a refused request (the status code is in the tag).
class _HttpStatus implements Exception {
  const _HttpStatus();
}

Map<String, String> _ingestHeaders(_BackgroundCredentials c) =>
    <String, String>{
      'X-Device-Key': '${c.deviceId}.${c.ingestKey}',
      'Content-Type': 'application/json',
    };

/// Reads the battery level, or null if unavailable (e.g. web, or the method
/// channel is not reachable from the background isolate). Bounded by a timeout
/// so a non-responsive method channel can't stall the callback indefinitely.
Future<int?> _readBattery() async {
  try {
    return await Battery()
        .batteryLevel
        .timeout(const Duration(seconds: 5));
  } catch (_) {
    return null;
  }
}

/// Builds the `POST /locations` body from a [LocationDto]. The motion state
/// arrives piggybacked on the location payload from the native side — the
/// earlier design read it through shared_preferences, which never worked
/// (native writes the plugin's own prefs file; Dart reads Flutter's), leaving
/// every background row's motion_state empty.
Map<String, dynamic> _buildBody(
  LocationDto location,
  String deviceId,
  int? batteryPct, {
  bool? charging,
}) {
  final Map<String, dynamic> body = <String, dynamic>{
    'device_id': deviceId,
    'ts': DateTime.fromMillisecondsSinceEpoch(
      location.time.toInt(),
      isUtc: true,
    ).toUtc().toIso8601String(),
    'lat': location.latitude,
    'lon': location.longitude,
    'motion_state': location.motionState,
    'source': 'background',
  };
  addBatteryFields(body, batteryPct, charging);
  if (location.accuracy > 0) body['accuracy_meters'] = location.accuracy;
  // Altitude is valid below sea level (negative), so send any finite value.
  if (location.altitude.isFinite) body['altitude_meters'] = location.altitude;
  body.addAll(speedFields(
    speedMps: location.speed,
    speedAccuracyMps: location.speedAccuracy,
    accuracyM: location.accuracy,
  ));
  if (location.heading >= 0) body['heading_deg'] = location.heading;
  return body;
}

/// POSTs a JSON body to the API with the given headers.
Future<http.Response> _post(
  String apiBaseUrl,
  Map<String, String> headers,
  String path,
  Map<String, dynamic> body,
) {
  return http
      .post(
        Uri.parse('$apiBaseUrl$path'),
        headers: headers,
        body: jsonEncode(body),
      )
      .timeout(_httpTimeout);
}

/// Foreground-facing control surface for the background location service.
class BackgroundLocationService {
  BackgroundLocationService._();

  /// Whether [start] should proceed to register the location update. Set true
  /// at [start] entry and false by [stop], so a [stop] that lands while [start]
  /// is still awaiting its async setup aborts the registration instead of
  /// leaving the foreground service running after logout.
  static bool _shouldRun = false;

  /// When [start] last began (this isolate), so a resume check does not start the service a second time right
  /// behind it.
  static DateTime? lastStartAt;

  /// Starts background location tracking.
  ///
  /// Tuned for battery: a 60-second interval is far less aggressive than the
  /// foreground reporter's continuous 10-meter stream, while still keeping the
  /// family's view of the user fresh. The distance filter is deliberately zero:
  /// with a displacement filter a stationary device produces no fixes at all,
  /// which would silence both position updates and liveness. The server dedups
  /// stationary points, so periodic fixes cost no storage and keep "last seen"
  /// fresh. While stationary the native side further drops to a slow,
  /// low-power request profile (see ActivityTransitionsManager), and the
  /// native liveness alarm drives [onHeartbeatTick] as a safety net.
  ///
  /// iOS has no interval: it registers with the slow request and the cadence
  /// maps every profile to a Core Location request (see
  /// ios_location_profile.dart and docs/developers/ios-location.md); the
  /// native plugin's 5 minute timer drives [onHeartbeatTick] there.
  static Future<void> start() async {
    _shouldRun = true;
    lastStartAt = DateTime.now();
    TrackingJournal.instance.record('service_start_requested');
    await BackgroundLocator.initialize();
    if (!_shouldRun) return;
    // The background isolate's foreground service needs background location
    // ("Allow all the time"). With only foreground ("While using the app")
    // access, Android 15+ rejects starting a `location` foreground service
    // unless the app is in the foreground — which crashes the app when start()
    // runs during startup. Only proceed when background access is granted.
    try {
      final LocationPermission permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.always) {
        TrackingJournal.instance.record('service_start_skipped', 'permission=${permission.name}');
        return;
      }
    } catch (_) {
      // checkPermission can throw on some platforms (e.g. web); proceed anyway
      // and let the plugin surface any remaining problem.
    }
    if (!_shouldRun) return;
    await _register(TrackingCadence().profile(DateTime.now().toUtc())
        // Fresh policy in background mode = the stationary profile.
        );
  }

  /// Registers (or re-registers) the plugin with the request described by
  /// [profile]. Used at start and as the fallback when the in-place native
  /// update is unavailable. Never throws.
  static Future<void> _register(CadenceProfile profile) async {
    final int seconds = (profile.gpsInterval.inMilliseconds / 1000).ceil();
    try {
      await BackgroundLocator.registerLocationUpdate(
        onLocationUpdate,
        heartbeatCallback: onHeartbeatTick,
        androidSettings: AndroidSettings(
          accuracy: profile.highAccuracy
              ? LocationAccuracy.HIGH
              : LocationAccuracy.BALANCED,
          interval: seconds < 1 ? 60 : seconds,
          distanceFilter: profile.distanceFilterM,
          wakeLockTime: 60,
          client: LocationClient.google,
          androidNotificationSettings: const AndroidNotificationSettings(
            notificationChannelName: 'Orbitly',
            notificationTitle: 'Orbitly',
            notificationMsg: 'Sharing your location with your circle',
            notificationBigMsg:
                'Orbitly is sharing your location in the background so your '
                'circle can see where you are.',
          ),
        ),
        // iOS registers with the slow request (nearest ten meters, 25 m);
        // the cadence then moves it with updateLocationRequest.
        iosSettings: iosRegistrationSettings(),
      );
    } catch (e) {
      // Never throw from start(): it is called fire-and-forget, and a failure
      // here (e.g. permission revoked mid-flight) must not crash the app.
      TrackingStats.instance.noteError('register_service', e);
    }
  }

  /// Stops background location tracking. [reason] is a short code for the tracking journal (`sharing_off`,
  /// `sign_out`).
  static Future<void> stop({String reason = 'unspecified'}) async {
    _shouldRun = false;
    // Runs in the UI isolate: the background isolate's state is dropped when it is torn down, or when it next
    // finds no credentials (sign-out); it cannot be cleared from here.
    _resetPolicyState();
    TrackingJournal.instance.record('service_stop_requested', 'reason=$reason');
    DirectPushService.instance.stop();
    await BackgroundLocator.unRegisterLocationUpdate();
  }

  /// Whether background location tracking is currently active.
  static Future<bool> isRunning() => BackgroundLocator.isServiceRunning();
}
