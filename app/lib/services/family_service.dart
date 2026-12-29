import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/member.dart';
import '../models/place.dart';
import 'alert_service.dart';
import 'api_client.dart';
import 'e2ee/last_positions.dart';
import 'e2ee/private_runtime.dart';
import 'bubble_service.dart';
import 'chat_service.dart';
import 'inbox_service.dart';
import 'member_avatar_cache.dart';
import 'member_mapper.dart';
import 'offline/offline_cache.dart';
import 'offline/offline_errors.dart';
import 'perf/perf_monitor.dart';
import 'place_service.dart';
import 'server_config.dart';
import 'token_storage.dart';
import 'watch/watch_bridge.dart';
import 'widget_snapshot.dart';
import 'perf/perf_profile.dart';

/// The caller's family summary from `GET /family`.
class FamilyInfo {
  const FamilyInfo({
    required this.name,
    required this.role,
    required this.userId,
  });

  final String name;

  /// The caller's role: "admin", "member", or "child".
  final String role;

  /// The caller's own user id.
  final String userId;
}

/// Fetches the family + members over REST and streams live location and avatar
/// metadata updates over the `/ws/stream` WebSocket.
///
/// Usage:
/// ```dart
/// final service = FamilyService(
///   onMembersChanged: (members) => setState(() => _members = members),
///   onUserId: (id) => setState(() => _userId = id),
/// );
/// final name = await service.fetchFamilyName();
/// final members = await service.fetchMembers();
/// await service.start(); // opens the WebSocket
/// // ... later:
/// service.dispose();
/// ```
///
/// The WebSocket authenticates by carrying the access token as the
/// `Sec-WebSocket-Protocol` subprotocol (never in the URL). On error/close it
/// reconnects with exponential backoff (1s → 2s → 4s … capped at 30s) and
/// re-fetches members so a missed `members` frame is recovered.
///
/// Connection death is not always observable: when a phone loses coverage, the
/// socket usually dies *silently* (half-open; carrier NAT mapping expired and
/// the server's close never arrives), so waiting for `onError`/`onDone` can
/// leave the app listening on a zombie socket forever. Two mechanisms make
/// recovery deterministic:
/// - an app-level `ping` frame sent on a fixed cadence (the server replies
///   `pong`), and
/// - an inbound-activity watchdog: if **no frame of any kind** arrives within
///   the dead-connection window, the socket is torn down and reconnected
///   regardless of what the socket object itself believes.
/// The OS connectivity watcher additionally forces an immediate reconnect on
/// network regain/handoff instead of waiting out the backoff timer.
class FamilyService {
  FamilyService({
    this.onMembersChanged,
    this.onUserId,
    this.onCircleGone,
    @visibleForTesting this.openSocket,
  });

  /// Injected in tests; defaults to [WebSocketChannel.connect].
  final WebSocketChannel Function(Uri uri, List<String> protocols)? openSocket;

  /// Fired whenever the member list is replaced or a member is updated.
  void Function(List<Member> members)? onMembersChanged;

  /// Fired once the `welcome` frame identifies the caller's own user id.
  void Function(String userId)? onUserId;

  /// Fired when the server says the subscribed circle no longer exists for the
  /// caller (deleted, left or removed). The owner should reload its circles
  /// and pick another.
  void Function(String circleId)? onCircleGone;

  /// Fired when someone in the subscribed circle changed their sharing, so the
  /// owner can refresh circle state.
  void Function()? onSharingChanged;

  /// Minimum spacing of UI notifications caused by live frames. A burst of
  /// `location` / `presence` frames (a driving family can push several per
  /// second) used to trigger one full map + sheet rebuild per frame; they are
  /// now coalesced into at most one notification per window (~4.5 per second)
  /// that carries the latest roster. The first frame after a quiet period is
  /// delivered immediately, and snapshots (REST fetch, `members` frame, circle
  /// switch) are never delayed.
  static const Duration uiCoalesceWindow = Duration(milliseconds: 220);

  Timer? _coalesceTimer;
  bool _coalescePending = false;

  /// Delivers the roster to the UI right now and (re)opens the coalesce window.
  void _emitNow() {
    _coalescePending = false;
    _coalesceTimer?.cancel();
    _coalesceTimer = null;
    PerfMonitor.instance.recordWsUiUpdate();
    HomeWidgetService.update(_members);
    WatchBridge.instance.onMembers(_members, selfId: _userId);
    onMembersChanged?.call(_members);
  }

  /// Rate-limited delivery for live frames: leading edge immediate, then at
  /// most one trailing delivery per [uiCoalesceWindow] with the newest data.
  void _emitCoalesced() {
    if (_disposed) return;
    if (_coalesceTimer != null) {
      _coalescePending = true;
      return;
    }
    PerfMonitor.instance.recordWsUiUpdate();
    HomeWidgetService.update(_members);
    WatchBridge.instance.onMembers(_members, selfId: _userId);
    onMembersChanged?.call(_members);
    _coalesceTimer = Timer(uiCoalesceWindow, _onCoalesceWindowEnd);
  }

  void _onCoalesceWindowEnd() {
    _coalesceTimer = null;
    if (_disposed || !_coalescePending) return;
    _coalescePending = false;
    PerfMonitor.instance.recordWsUiUpdate();
    HomeWidgetService.update(_members);
    WatchBridge.instance.onMembers(_members, selfId: _userId);
    onMembersChanged?.call(_members);
    _coalesceTimer = Timer(uiCoalesceWindow, _onCoalesceWindowEnd);
  }

  /// The circle the member list and stream are scoped to: null = legacy
  /// (primary circle, unscoped), `all`, or a circle id.
  String? _circleId;

  /// Bumped on every scope change; responses started under an older scope are
  /// dropped so a quick switch can never show the previous circle's people.
  int _scopeGeneration = 0;

  List<Member> _members = <Member>[];
  List<Place> _places = <Place>[];

  // Local-first roster (docs/design/OFFLINE_RESILIENCE.md): the raw rows of the last answer, kept
  // current from live frames and written (encrypted) at most every 30 seconds.
  Map<String, Map<String, dynamic>> _rawRoster = <String, Map<String, dynamic>>{};
  String? _rosterKey;
  bool _servedFromCache = false;
  DateTime? _cachedSince;
  Timer? _rosterWriteTimer;

  /// True while the people shown come from the phone's memory, not from the server.
  bool get servedFromCache => _servedFromCache;

  /// When the cached roster was last refreshed from the server (null when live).
  DateTime? get cachedSince => _servedFromCache ? _cachedSince : null;

  void _noteLiveLocation(Map<String, dynamic> frame, String id) {
    final Map<String, dynamic>? row = _rawRoster[id];
    if (row == null || _rosterKey == null) return;
    for (final String k in const <String>['lat', 'lon', 'ts', 'accuracy_meters', 'battery_pct', 'speed_mps', 'heading_deg', 'motion_state', 'last_seen_at']) {
      if (frame.containsKey(k)) row[k] = frame[k];
    }
    // Charging travels with the battery reading (absent = unknown).
    if (frame.containsKey('battery_pct') || frame.containsKey('charging')) {
      row['charging'] = frame['charging'] == true;
    }
    _rosterWriteTimer ??= Timer(const Duration(seconds: 30), () {
      _rosterWriteTimer = null;
      final String? key = _rosterKey;
      if (key == null || _disposed) return;
      unawaited(OfflineCache.instance.write(key, _rawRoster.values.toList()));
    });
  }
  String? _userId;

  /// Cadence of the app-level WebSocket ping and of the inbound-activity
  /// watchdog check. Keep in sync with the server's expectations (the backend
  /// pings every 30s from its own writeLoop; the two heartbeats are
  /// independent and both fine).
  static const Duration _pingInterval = Duration(seconds: 30);

  /// How long the socket may receive **no frame at all** before it is treated
  /// as dead and force-reconnected. Three ping intervals: one lost pong can
  /// still be jitter; three means the path is gone.
  static const Duration _deadConnectionTimeout = Duration(seconds: 90);

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  Timer? _stalenessTimer;

  /// App-level ping timer, created with the socket and torn down with it.
  Timer? _pingTimer;

  /// Resets the reconnect backoff only after a connection has stayed up for
  /// [_stableAfter]. Resetting on the first frame let a server that accepts
  /// and immediately drops the socket be retried every second forever.
  Timer? _stableTimer;
  static const Duration _stableAfter = Duration(seconds: 10);

  /// Coalesces bursts of OS connectivity events (Wi-Fi / cellular flaps) into
  /// one reconnect.
  Timer? _connectivityDebounce;
  static const Duration _connectivityDebounceWindow =
      Duration(milliseconds: 800);

  /// Inbound-silence watchdog timer, created with the socket.
  Timer? _watchdogTimer;

  /// OS connectivity watcher, owned for the service's lifetime once [start]
  /// has been called.
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  /// When the last frame of ANY kind arrived on the socket. Any inbound frame
  /// (pong, presence, location, snapshot…) proves the path is alive; the
  /// watchdog reconnects when this goes stale.
  DateTime _lastInboundFrameAt = DateTime.now();

  /// Whether [start] has been called. Gates the connectivity watcher: without
  /// a started session (e.g. the initial load failed and the screen is showing
  /// its error card) there is no socket to manage.
  bool _started = false;

  bool _disposed = false;
  int _attempt = 0;

  /// The caller's own user id (from the `welcome` frame), or null until known.
  String? get userId => _userId;

  /// The circle scope currently applied (null = legacy, unscoped).
  String? get circleId => _circleId;

  /// Whether a frame labelled [frameCircle] belongs to scope [scope]. Unlabelled
  /// frames (older servers, `avatar`, `alert`) always apply; with scope null
  /// or `all` every labelled frame applies.
  static bool frameInScope(String? scope, String? frameCircle) {
    if (frameCircle == null || frameCircle.isEmpty) return true;
    if (scope == null || scope == 'all') return true;
    return scope == frameCircle;
  }

  /// Switches the scope. Clears the roster (so the old circle's people never
  /// linger), re-subscribes the open socket and loads the new roster over REST.
  /// Safe to call repeatedly and quickly: only the latest call's data lands.
  Future<void> setCircle(String? circleId) async {
    if (_circleId == circleId) return;
    _circleId = circleId;
    final int gen = ++_scopeGeneration;
    _members = <Member>[];
    _rawRoster = <String, Map<String, dynamic>>{};
    _rosterKey = null;
    _emitNow();
    _sendSubscribe();
    try {
      await fetchMembers();
      if (gen == _scopeGeneration && !_disposed) _emitNow();
    } catch (_) {
      // The subscribe snapshot or the next reconnect recovers.
    }
  }

  /// Sets the scope without fetching or re-subscribing; used before the first
  /// load, when the roster fetch and socket connect read the scope themselves.
  void scopeTo(String? circleId) {
    if (_circleId == circleId) return;
    _circleId = circleId;
    _scopeGeneration++;
    // Nothing of the previous circle stays, so the new one's cached roster can be shown.
    _members = <Member>[];
    _rawRoster = <String, Map<String, dynamic>>{};
    _rosterKey = null;
  }

  void _sendSubscribe() {
    final WebSocketChannel? channel = _channel;
    if (channel == null) return;
    try {
      channel.sink.add(jsonEncode(<String, String>{
        'type': 'subscribe',
        'circle_id': _circleId ?? 'all',
      }));
    } catch (_) {
      _scheduleReconnect();
    }
  }

  /// The current member list (live-updated).
  List<Member> get members => List<Member>.unmodifiable(_members);

  /// `GET /family` → the family name.
  Future<String> fetchFamilyName() async {
    final FamilyInfo info = await fetchFamily();
    return info.name;
  }

  /// `GET /family` → the caller's family summary (name, role, user id).
  Future<FamilyInfo> fetchFamily() async {
    dynamic data;
    try {
      data = await ApiClient.get('/family');
      unawaited(OfflineCache.instance.write('family', data));
    } catch (e) {
      if (!isOfflineError(e)) rethrow;
      final CacheEntry? c = await OfflineCache.instance.read('family');
      if (c == null) rethrow;
      data = c.data;
    }
    final Map<String, dynamic> map = Map<String, dynamic>.from(data as Map);
    return FamilyInfo(
      name: map['name'] as String? ?? 'Family',
      role: map['role'] as String? ?? 'member',
      userId: map['user_id'] as String? ?? '',
    );
  }

  /// [fetchFamily] for screens that only need the caller's own id and role. A person who is only in app-made
  /// circles has no family record (the server answers 404): they are an ordinary member.
  Future<FamilyInfo> fetchFamilyOrSelf() async {
    try {
      return await fetchFamily();
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
      return FamilyInfo(name: 'Circle', role: 'member', userId: (await ApiClient.getProfile()).id);
    }
  }

  /// `GET /family/members` → the mapped member list.
  ///
  /// Also populates the internal [_members] list so a `location` frame that
  /// arrives between this fetch and the WebSocket `members` snapshot is not
  /// dropped (it can be matched against the freshly fetched members).
  /// The roster this phone last saw for the current scope, for painting the map at once while the server is asked
  /// for the live one. Null when there is none. It does not mark the roster as "served from cache" (no offline banner).
  Future<List<Member>?> cachedMembers() async {
    final int gen = _scopeGeneration;
    final String cacheKey = 'roster/${_circleId ?? 'legacy'}';
    try {
      final CacheEntry? c = await OfflineCache.instance.read(cacheKey);
      if (c == null || c.data is! List) return null;
      if (gen != _scopeGeneration || _members.isNotEmpty) return null; // a live roster got here first
      final List<Member> mapped = (c.data as List<dynamic>)
          .whereType<Map>()
          .map((Map e) => memberFromJson(Map<String, dynamic>.from(e)))
          .toList();
      if (mapped.isEmpty) return null;
      return _replaceMembers(mapped);
    } catch (_) {
      return null;
    }
  }

  Future<List<Member>> fetchMembers() async {
    final int gen = _scopeGeneration;
    final String? scope = _circleId;
    // Places are independent of the roster: request them side by side (the
    // place list is cached briefly, so most calls cost no request at all).
    final Future<void> placesLoad = _refreshPlaces();
    final String cacheKey = 'roster/${scope ?? 'legacy'}';
    List<dynamic> list;
    try {
      final dynamic data = await ApiClient.get(
        scope == null
            ? '/family/members'
            : '/family/members?circle_id=${Uri.encodeQueryComponent(scope)}',
      );
      list = data as List<dynamic>;
      _servedFromCache = false;
      _rawRoster = <String, Map<String, dynamic>>{
        for (final dynamic e in list)
          if (e is Map<String, dynamic> && (e['id'] ?? e['user_id']) is String) (e['id'] ?? e['user_id']) as String: e,
      };
      _rosterKey = cacheKey;
      unawaited(OfflineCache.instance.write(cacheKey, list));
    } catch (e) {
      // Server unreachable: show the last roster this phone saw, with the time of each
      // position, so people are never blank because the server is down.
      if (!isOfflineError(e)) rethrow;
      final CacheEntry? c = await OfflineCache.instance.read(cacheKey);
      if (c == null || c.data is! List) rethrow;
      list = c.data as List<dynamic>;
      _servedFromCache = true;
      _cachedSince = c.savedAt;
      _rosterKey = cacheKey;
      _rawRoster = <String, Map<String, dynamic>>{
        for (final dynamic e in list)
          if (e is Map && (e['id'] ?? e['user_id']) is String) (e['id'] ?? e['user_id']) as String: Map<String, dynamic>.from(e),
      };
    }
    final List<Member> mapped = list
        .map((dynamic e) => memberFromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    // Places only put a name on a stationary member: never hold the roster back for them for long.
    await placesLoad.timeout(const Duration(milliseconds: 800), onTimeout: () {});
    if (gen != _scopeGeneration) return _members; // superseded by a newer scope
    return _replaceMembers(mapped);
  }

  /// Reloads saved places so a member standing still at Home/Work is labeled
  /// with that place instead of a generic "Stationary". Failures keep the
  /// last known list — members still render without place names.
  Future<void> _refreshPlaces() async {
    try {
      _places = await PlaceService.fetchPlaces();
    } catch (_) {
      // Keep whatever we already have.
    }
  }

  /// Opens the WebSocket and begins streaming live updates.
  Future<void> start() async {
    _disposed = false;
    _started = true;
    _attempt = 0;
    _startStalenessTimer();
    _listenForConnectivity();
    await _connect();
  }

  /// Re-fetches members over REST and publishes them via [onMembersChanged].
  ///
  /// Used when the app returns to the foreground: the socket may still be
  /// mid-repair (or the app sat backgrounded for hours), so this bounds how
  /// long the map can show a stale snapshot to one REST round-trip. Refreshes
  /// the access token as a side effect when it has expired, via the API
  /// client's 401 → refresh path. Never throws.
  Future<void> refreshMembers() async {
    if (_disposed) return;
    try {
      await fetchMembers();
      _emitNow();
    } catch (_) {
      // Keep the previous snapshot; the reconnect chain and connectivity
      // watcher will retry.
    }
  }

  /// Periodically re-evaluates each member's staleness so a member whose
  /// updates stop (phone off / no signal) transitions to the grey "stopped"
  /// status even though no `location` frame arrives for them.
  void _startStalenessTimer() {
    _stalenessTimer?.cancel();
    _stalenessTimer = Timer.periodic(PerfProfile.current.stalenessTick, (_) {
      if (_disposed || _members.isEmpty) return;
      final List<Member> refreshed = _members.map(refreshStaleness).toList();
      var changed = false;
      for (int i = 0; i < _members.length; i++) {
        if (!identical(refreshed[i], _members[i])) {
          changed = true;
          break;
        }
      }
      if (changed) {
        _members = refreshed;
        _emitCoalesced();
      }
    });
  }

  /// Counts connection attempts, so one overtaken while it waited (for the
  /// token, or for the roster before a retry) stops instead of replacing the
  /// newer socket.
  int _connectRun = 0;

  Future<void> _connect() async {
    if (_disposed) return;
    final int run = ++_connectRun;

    String? token;
    try {
      token = await TokenStorage.readAccessToken();
      // The server closes sockets at access-token expiry, so a reconnect with
      // the stored (now expired) token would be rejected with 401 in a loop
      // on a phone with no other API traffic. Renew through the refresh token
      // first; an offline/unreachable result keeps the stored token.
      if (accessTokenNeedsRefresh(token, DateTime.now())) {
        try {
          await ApiClient.checkSession();
          token = await TokenStorage.readAccessToken();
        } catch (_) {
          // keep the stored token
        }
      }
    } catch (_) {
      // Treat a secure-storage failure like a missing token: stay inside the
      // retry chain instead of throwing out of an async callback. A real
      // logout disposes this service, cancelling the retry timer.
      token = null;
    }
    if (_disposed || run != _connectRun) return;
    if (token == null) {
      // No usable session yet. Keep the reconnect chain alive so a transient
      // storage hiccup cannot kill the stream for the whole session.
      _scheduleReconnect();
      return;
    }

    // Drop any previous socket first so repeated starts/reconnects never leak
    // a half-open channel (this also makes reconnect-after-connect safe when
    // the connectivity watcher races a scheduled reconnect).
    _teardownSocket();

    final WebSocketChannel channel = openSocket?.call(_wsUri(), <String>[token]) ??
        WebSocketChannel.connect(_wsUri(), protocols: <String>[token]);
    _channel = channel;
    _lastInboundFrameAt = DateTime.now();
    _subscription = channel.stream.listen(
      _onFrame,
      onError: (Object _) => _scheduleReconnect(),
      onDone: _scheduleReconnect,
      cancelOnError: true,
    );

    // Heartbeat: a socket can die with no error event and no failed write
    // (half-open after losing coverage — the client used to send nothing and
    // protocol-level pings are consumed below the stream API). Generate
    // traffic so the server sees liveness, and monitor inbound silence so the
    // client detects a dead path even when every write "succeeds" into the
    // void (TCP send buffers swallow writes to a black hole).
    _stableTimer = Timer(_stableAfter, () => _attempt = 0);
    _pingTimer = Timer.periodic(_pingInterval, (_) => _sendPing());
    _watchdogTimer = Timer.periodic(_pingInterval, (_) => _checkLiveness());
  }

  /// Sends one app-level ping frame. The backend's read loop replies `pong`
  /// through its single-writer send channel. A thrown write means the socket
  /// is dead; reconnect immediately rather than waiting for the watchdog.
  void _sendPing() {
    final WebSocketChannel? channel = _channel;
    if (channel == null) return;
    try {
      channel.sink.add(jsonEncode(<String, String>{'type': 'ping'}));
    } catch (_) {
      _scheduleReconnect();
    }
  }

  /// Force-reconnects if no frame of any kind arrived inside the
  /// dead-connection window. This is the detector for silently dead sockets:
  /// neither `onError` nor `onDone` ever fires for them, so inbound silence is
  /// the only reliable signal.
  void _checkLiveness() {
    if (DateTime.now().difference(_lastInboundFrameAt) >
        _deadConnectionTimeout) {
      _scheduleReconnect();
    }
  }

  /// Cancels the socket's timers and subscription and closes the channel, so
  /// reconnects/start cycles can never leak a half-open socket.
  void _teardownSocket() {
    _stableTimer?.cancel();
    _stableTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _subscription?.cancel();
    _subscription = null;
    final WebSocketChannel? channel = _channel;
    _channel = null;
    if (channel != null) {
      try {
        channel.sink.close();
      } catch (_) {
        // The sink may already be dead; nothing to recover.
      }
    }
  }

  @visibleForTesting
  void debugHandleFrame(String raw) => _onFrame(raw);

  void _onFrame(dynamic raw) {
    final bool applied = _handleFrame(raw);
    PerfMonitor.instance.recordWsFrame(applied: applied);
  }

  /// Parses and applies one frame; true when it changed state.
  bool _handleFrame(dynamic raw) {
    // Any frame — even a malformed or unknown one — proves the connection
    // path is alive, so reset the watchdog before parsing.
    _lastInboundFrameAt = DateTime.now();
    if (raw is! String) return false;
    final Map<String, dynamic> map;
    try {
      map = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return false; // Ignore malformed frames.
    }

    // A frame labelled with another circle (a late snapshot from before a
    // switch, or a per-circle copy for a circle we are not viewing) is dropped.
    final dynamic label = map['circle_id'];
    if ((map['type'] == 'members' ||
            map['type'] == 'location' ||
            map['type'] == 'presence') &&
        !frameInScope(_circleId, label is String ? label : null)) {
      return false;
    }

    switch (map['type']) {
      case 'circle_removed':
        final dynamic gone = map['circle_id'];
        if (gone is String && gone.isNotEmpty) onCircleGone?.call(gone);
        return true;
      case 'error':
        if (map['code'] == 'circle_not_found' && _circleId != null) {
          onCircleGone?.call(_circleId!);
        }
        return true;
      case 'sharing':
        onSharingChanged?.call();
        return true;
      case 'welcome':
        final String? id = map['user_id'] as String?;
        if (id != null) {
          _userId = id;
          AlertEvents.selfUserId = id;
          ChatEvents.selfUserId = id;
          // Catch up the chat badge after every (re)connect.
          unawaited(ChatEvents.refreshUnread());
          ChatEvents.notifyReconnected();
          onUserId?.call(id);
        }
        return true;
      case 'members':
        final List<dynamic> list =
            (map['members'] as List<dynamic>?) ?? const [];
        final List<Member> mapped = list
            .map((dynamic e) => memberFromJson(e as Map<String, dynamic>))
            .toList();
        _replaceMembers(mapped);
        _servedFromCache = false;
        _rawRoster = <String, Map<String, dynamic>>{
          for (final dynamic e in list)
            if (e is Map && (e['id'] ?? e['user_id']) is String) (e['id'] ?? e['user_id']) as String: Map<String, dynamic>.from(e),
        };
        _rosterKey ??= 'roster/${_circleId ?? 'legacy'}';
        // Backoff is reset by [_stableTimer] once the connection holds.
        _emitNow();
        return true;
      case 'location':
        return _applyLocation(map);
      case 'e2ee_item':
        // Ciphertext of a Private circle: verified and decrypted by the runtime,
        // which feeds the result back through [applySealedLocation].
        unawaited(PrivateRuntime.instance.onWireFrame(map).catchError((Object _) => false));
        return true;
      case 'presence':
        return _applyPresence(map);
      case 'avatar':
        return _applyAvatar(map);
      case 'chat':
        return ChatEvents.handleFrame(map);
      case 'chat_edit':
        return ChatEvents.handleEditFrame(map);
      case 'chat_delete':
        return ChatEvents.handleDeleteFrame(map);
      case 'chat_read':
        return ChatEvents.handleReadFrame(map);
      case 'alert':
      case 'alert_ack':
        AlertEvents.handleFrame(map);
        return true;
      case 'checkin':
        InboxStore.instance.handleFrame(map);
        return true;
      case 'bubble':
        BubbleStore.instance.handleFrame(map);
        return true;
    }
    return false;
  }

  /// Applies a decrypted position of a Private circle member (a synthetic
  /// `location` frame built by [PrivateRuntime]). Same scoping rule as a
  /// server frame.
  void applySealedLocation(Map<String, dynamic> map) {
    if (_disposed) return;
    final dynamic label = map['circle_id'];
    if (!frameInScope(_circleId, label is String ? label : null)) return;
    _applyLocation(map);
  }

  bool _applyLocation(Map<String, dynamic> map) {
    final String? id = map['user_id'] as String?;
    if (id == null) return false;
    final int index = _members.indexWhere((Member m) => m.id == id);
    if (index < 0) return false;
    final Member before = _members[index];
    final bool older = isOlderFix(before, map);
    final Member updated = memberFromLocationUpdate(before, map);
    if (identical(updated, before)) return false; // an older fix, nothing new
    _members[index] =
        applyPlaceAddress(updated, placesForScope(_places, _circleId));
    _servedFromCache = false; // a live frame means the server is talking again
    if (older) {
      // The stored roster keeps the newer position too.
      final String? seen = updated.lastSeen?.toIso8601String();
      _noteLiveLocation(
          <String, dynamic>{if (seen != null) 'last_seen_at': seen}, id);
    } else {
      _noteLiveLocation(map, id);
    }
    _emitCoalesced();
    return true;
  }

  /// Applies a `presence` liveness frame (no position change): refreshes the
  /// member's "last seen" so a stationary but reporting member does not flip
  /// to grey "stopped".
  bool _applyPresence(Map<String, dynamic> map) {
    final String? id = map['user_id'] as String?;
    if (id == null) return false;
    final int index = _members.indexWhere((Member m) => m.id == id);
    if (index < 0) return false;
    final Member updated = applyPlaceAddress(
      memberFromPresenceUpdate(_members[index], map),
      placesForScope(_places, _circleId),
    );
    if (identical(updated, _members[index])) return false;
    _members[index] = updated;
    _emitCoalesced();
    return true;
  }

  /// Applies an `avatar` metadata frame and clears the old private image bytes
  /// so visible avatar widgets fetch the replacement immediately.
  bool _applyAvatar(Map<String, dynamic> map) {
    final String? id = map['user_id'] as String?;
    if (id == null) return false;
    final int index = _members.indexWhere((Member m) => m.id == id);
    if (index < 0) return false;

    final Member updated = memberFromAvatarUpdate(_members[index], map);
    if (identical(updated, _members[index])) return false;

    MemberAvatarCache.instance.invalidate(id);
    _members[index] = updated;
    _emitCoalesced();
    return true;
  }

  /// Replaces the member snapshot while releasing private image bytes for
  /// changed or removed avatar metadata.
  ///
  /// A REST response or `members` WebSocket snapshot can arrive after a newer
  /// avatar frame. Preserve the highest known durable revision in that case so
  /// an older snapshot never makes a fresh photo disappear or reappear.
  List<Member> _replaceMembers(List<Member> incoming) {
    final Map<String, Member> previousById = <String, Member>{
      for (final Member member in _members) member.id: member,
    };
    final Set<String> incomingIds = incoming
        .map((Member member) => member.id)
        .where((String id) => id.isNotEmpty)
        .toSet();

    for (final Member previous in _members) {
      if (previous.id.isNotEmpty && !incomingIds.contains(previous.id)) {
        MemberAvatarCache.instance.invalidate(previous.id);
      }
    }

    final List<Member> reconciled = incoming.map((Member candidate) {
      final Member? previous = previousById[candidate.id];
      if (previous == null) return candidate;

      // The version changes atomically with every avatar upload/removal. A
      // snapshot at the same or a lower revision cannot authoritatively change
      // avatar metadata, so retain the newest metadata already observed.
      final Member next = candidate.avatarVersion <= previous.avatarVersion
          ? candidate.copyWithAvatar(
              hasAvatar: previous.hasAvatar,
              avatarUpdatedAt: previous.avatarUpdatedAt,
              avatarVersion: previous.avatarVersion,
            )
          : candidate;

      if (_avatarMetadataChanged(previous, next) && previous.id.isNotEmpty) {
        MemberAvatarCache.instance.invalidate(previous.id);
      }
      return next;
    }).toList();

    _members = reconciled
        .map((Member m) => applyPlaceAddress(m, placesForScope(_places, _circleId)))
        .toList();
    // Private circles carry no server positions: put the last known one back at once (from memory, so the roster
    // never flashes "No location yet" between a snapshot and the async replay), then replay for the rest.
    _members = _members.map(_withLastKnown).toList();
    unawaited(PrivateRuntime.instance.replayLatest().catchError((Object _) {}));
    return _members;
  }

  /// A member the server sent without a position, but whose phone shared one with this phone before.
  Member _withLastKnown(Member m) {
    if (m.position != null || m.id.isEmpty) return m;
    final LastPosition? p = PrivateRuntime.instance.lastKnown(m.id, circleId: (_circleId == null || _circleId == 'all') ? null : _circleId);
    if (p == null) return m;
    return applyPlaceAddress(memberFromLocationUpdate(m, p.toFrame()), placesForScope(_places, _circleId));
  }

  bool _avatarMetadataChanged(Member before, Member after) {
    return before.hasAvatar != after.hasAvatar ||
        before.avatarVersion != after.avatarVersion ||
        before.avatarUpdatedAt != after.avatarUpdatedAt;
  }

  /// Schedules a reconnect with exponential backoff, re-fetching members first
  /// so any missed `members` frame is recovered.
  void _scheduleReconnect() {
    if (_disposed) return;
    // Tear down whatever socket state we have (including the heartbeat and
    // watchdog timers) so the retry always begins from a clean slate.
    _teardownSocket();

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(_backoff(), () async {
      if (_disposed) return;
      final int run = _connectRun;
      try {
        await fetchMembers();
        _emitNow();
      } catch (_) {
        // Keep the previous members; the next reconnect will retry the fetch.
      }
      if (run != _connectRun) return; // reconnected meanwhile
      await _connect();
    });
  }

  /// 1s → 2s → 4s → 8s → 16s → 30s (capped).
  Duration _backoff() {
    final int exp = _attempt < 5 ? _attempt : 5;
    _attempt++;
    final int seconds = math.min(1 << exp, 30);
    return Duration(seconds: seconds);
  }

  /// Derives the WebSocket URL from the configured API base URL by swapping
  /// the scheme (https→wss, http→ws) and appending `/ws/stream`.
  Uri _wsUri() {
    final Uri base = Uri.parse(ServerConfig.instance.apiBaseUrl);
    final String scheme = base.scheme == 'https' ? 'wss' : 'ws';
    return base.replace(
      scheme: scheme,
      path: '/ws/stream',
      queryParameters:
          _circleId == null ? null : <String, String>{'circle_id': _circleId!},
    );
  }

  /// Subscribes to OS connectivity changes for the service's lifetime
  /// (idempotent). Events only matter once [start] has created a session.
  void _listenForConnectivity() {
    _connectivitySub ??=
        Connectivity().onConnectivityChanged.listen(_onConnectivityChanged);
  }

  /// Reconnects immediately when the OS reports a working network. This is the
  /// fast-recovery trigger: without it, a regained connection can sit idle
  /// while the backoff timer holds a reconnect up to 30s in the future — and
  /// silently-dead zombie sockets (the hiking case) produce no event at all,
  /// which is what the ping/watchdog pair above is for.
  void _onConnectivityChanged(List<ConnectivityResult> results) {
    if (_disposed || !_started) return;
    final bool connected = results
        .any((ConnectivityResult result) => result != ConnectivityResult.none);
    if (!connected) {
      // Losing the radio: there is nothing useful to do until a network
      // exists; the watchdog tears the dead socket down on its own schedule.
      return;
    }
    // Network regained (or a Wi-Fi ⇄ cellular handoff): a fresh connection
    // revalidates DNS, routing, and NAT mappings. Flapping networks emit
    // several events in a row, so they are debounced into one reconnect.
    // Idempotent — teardown runs before every connect.
    _connectivityDebounce?.cancel();
    _connectivityDebounce = Timer(_connectivityDebounceWindow, _forceReconnect);
  }

  /// Tears down the current socket (if any) and reconnects immediately with
  /// the backoff reset. Callers: the connectivity watcher and
  /// [reconnectIfSilent].
  void _forceReconnect() {
    if (_disposed) return;
    _attempt = 0;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _teardownSocket();
    unawaited(_connect());
  }

  /// How long a healthy socket can be silent: the server answers a ping every
  /// [_pingInterval].
  static const Duration silentSocketAfter = Duration(seconds: 35);

  /// Coming back to the app: replaces the socket at once when nothing arrived
  /// on it for longer than [silentSocketAfter], instead of waiting for the
  /// watchdog or a backoff timer. Returns whether it reconnects.
  bool reconnectIfSilent({DateTime? now}) {
    if (_disposed || !_started) return false;
    final Duration silent =
        (now ?? DateTime.now()).difference(_lastInboundFrameAt);
    if (silent <= silentSocketAfter) return false;
    _forceReconnect();
    return true;
  }

  /// Closes the WebSocket and cancels any pending reconnect + staleness timer.
  void dispose() {
    _disposed = true;
    _started = false;
    _connectivitySub?.cancel();
    _connectivitySub = null;
    _connectivityDebounce?.cancel();
    _connectivityDebounce = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _stalenessTimer?.cancel();
    _stalenessTimer = null;
    _coalesceTimer?.cancel();
    _coalesceTimer = null;
    _rosterWriteTimer?.cancel();
    _rosterWriteTimer = null;
    _teardownSocket();
    MemberAvatarCache.instance.clear();
  }
}

/// Whether [token] (a JWT) is missing, unparseable, or expires within
/// [skew] of [now]. Used to renew the access token before a socket reconnect.
@visibleForTesting
bool accessTokenNeedsRefresh(String? token, DateTime now,
    {Duration skew = const Duration(seconds: 30)}) {
  if (token == null) return false; // nothing to refresh; caller handles null
  try {
    final List<String> parts = token.split('.');
    if (parts.length < 2) return true;
    final Object? payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    final Object? exp = payload is Map ? payload['exp'] : null;
    if (exp is! num) return true;
    return DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000)
        .isBefore(now.add(skew));
  } catch (_) {
    return true;
  }
}
