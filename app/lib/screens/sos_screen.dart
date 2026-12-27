import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/alert.dart';
import '../services/alert_reach.dart';
import '../services/alert_service.dart';
import '../services/api_client.dart';
import '../models/emergency_contact.dart';
import '../services/e2ee/private_runtime.dart';
import '../services/emergency_contact_service.dart';
import '../services/offline/offline_queue.dart';
import '../services/offline/queued_alert_outcome.dart';
import '../services/offline/offline_sync.dart';
import '../services/offline/server_reachability.dart';
import '../services/offline/sos_sms_fallback.dart';
import '../services/person_launcher.dart';
import '../services/location_reporter.dart';
import '../services/location_service.dart';
import '../services/server_features.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/nobody_told.dart';
import '../widgets/safety_kit.dart';
import 'alert_status_screen.dart';
import 'safety_screen.dart';
import '../services/error_copy.dart';

/// The SOS flow: a first-run explainer, tap-to-send (with confirm),
/// press-and-hold (discreet countdown), and slide-to-cancel.
///
/// * First open explains that the red button is live and that Practice
///   does not notify anyone. Emergency contacts are added on Safety.
/// * **Tap** asks before sending. **Hold** starts a 10-second countdown;
///   slide left to abort.
/// * **I'm safe** resolves the last real SOS, including after leaving
///   and coming back.
class SosScreen extends StatefulWidget {
  const SosScreen({
    super.key,
    this.smsConfigured,
    this.alertService = const AlertService(),
    this.dialer = const EmergencyDialer(),
  });

  final AlertService alertService;
  final EmergencyDialer dialer;

  /// When null, uses [ServerFeatures.smsConfigured].
  final bool? smsConfigured;

  /// The first words of a text to the emergency contacts when nobody could be told.
  static const String contactText = 'I need help. This is an SOS from my phone.';

  static const String _alertIdKey = 'sos_active_alert_id';
  static const String _alertAtKey = 'sos_active_alert_at';
  static const String _alertNobodyKey = 'sos_active_alert_nobody';

  /// Keeps the active SOS for the next time this screen opens. With [nobody] it must not say "sent" then.
  static Future<void> remember(String id, {required bool nobody}) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_alertIdKey, id);
    await prefs.setInt(_alertAtKey, DateTime.now().millisecondsSinceEpoch);
    await prefs.setBool(_alertNobodyKey, nobody);
  }

  @override
  State<SosScreen> createState() => _SosScreenState();
}

enum _SosPhase {
  loading,
  intro,
  idle,
  holding,
  countdown,
  practice,
  sending,
  sent,

  /// The server took it (or refused it: no circle) and there is nobody it can tell.
  nobody,

  /// Saved on the phone, not delivered yet: the server cannot be reached.
  queued,
  practiceDone,
  cancelled,
  resolved,
}

class _SosScreenState extends State<SosScreen> {
  static const String _introKey = 'sos_intro_seen';
  static const Duration _activeAlertTtl = Duration(hours: 24);

  _SosPhase _phase = _SosPhase.loading;
  int _countdown = 10;
  Timer? _timer;
  bool _practice = false;
  String? _alertId;
  String? _error;

  /// The server's reason when it refused the SOS because the person is in no circle.
  String? _noCircleReason;

  /// Where the last SOS was sent from, for the text to the emergency contacts.
  double? _lat;
  double? _lon;

  /// The SOS waiting on this phone (server unreachable), if any.
  QueuedItem? _queuedSos;
  List<EmergencyContact> _contacts = const <EmergencyContact>[];

  @override
  void initState() {
    super.initState();
    OfflineQueue.instance.onDelivered.add(_onQueueDelivered);
    OfflineQueue.instance.onRejected.add(_onQueueRejected);
    QueuedAlertOutcome.screens.add(_shows);
    _restore();
    // Keeps the emergency numbers on the phone (cached) for the "text my contacts" fallback.
    unawaited(EmergencyContactService().list().then((List<EmergencyContact> l) {
      if (mounted) setState(() => _contacts = l);
    }).catchError((Object _) {}));
  }

  @override
  void dispose() {
    OfflineQueue.instance.onDelivered.remove(_onQueueDelivered);
    OfflineQueue.instance.onRejected.remove(_onQueueRejected);
    QueuedAlertOutcome.screens.remove(_shows);
    _timer?.cancel();
    super.dispose();
  }

  static bool _isSos(QueuedItem item) => item.kind == QueueKind.sos;
  final bool Function(QueuedItem) _shows = _isSos;

  /// The server looked at the waiting SOS and refused it for good: never leave the person believing it is
  /// still on its way. Say so and what to do.
  void _onQueueRejected(QueuedItem item, String reason, Object? error) {
    if (item.kind != QueueKind.sos || !mounted) return;
    LocationReporter.stopSosBurst();
    if (error != null && isNoCircleError(error)) {
      _placeOf(item);
      setState(() {
        _queuedSos = null;
        _noCircleReason = (error as ApiException).message;
        _phase = _SosPhase.nobody;
      });
      return;
    }
    setState(() {
      _queuedSos = null;
      _phase = _SosPhase.idle;
      _error = 'SOS was not sent: the server refused it ($reason). Call emergency services, '
          'or text your emergency contacts.';
    });
  }

  void _placeOf(QueuedItem item) {
    _lat = (item.meta['lat'] as num?)?.toDouble();
    _lon = (item.meta['lon'] as num?)?.toDouble();
  }

  /// The queued SOS finally reached the server: carry on as a normal sent SOS.
  void _onQueueDelivered(QueuedItem item, dynamic response) {
    if (item.kind != QueueKind.sos || !mounted) return;
    final String? id = _alertIdFrom(response);
    if (id != null) {
      final bool nobody = nobodyTold(response);
      _placeOf(item);
      unawaited(SosScreen.remember(id, nobody: nobody));
      setState(() {
        _alertId = id;
        _queuedSos = null;
        _noCircleReason = null;
        _phase = nobody ? _SosPhase.nobody : _SosPhase.sent;
      });
    } else {
      // Delivered as "already notified a moment ago": nothing more to track.
      setState(() {
        _queuedSos = null;
        _phase = _SosPhase.idle;
      });
    }
  }

  Future<void> _restore() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final bool seen = prefs.getBool(_introKey) ?? false;
    final String? storedId = prefs.getString(SosScreen._alertIdKey);
    final int? sentAtMs = prefs.getInt(SosScreen._alertAtKey);
    final bool alertFresh = storedId != null &&
        storedId.isNotEmpty &&
        sentAtMs != null &&
        DateTime.now().difference(
              DateTime.fromMillisecondsSinceEpoch(sentAtMs),
            ) <
            _activeAlertTtl;

    if (!mounted) return;
    final List<QueuedItem> waiting = await OfflineQueue.instance.items(kind: QueueKind.sos);
    if (!mounted) return;
    if (waiting.isNotEmpty) {
      setState(() {
        _queuedSos = waiting.first;
        _phase = _SosPhase.queued;
      });
      return;
    }
    if (alertFresh) {
      final bool stillActive = await _alertStillActive(storedId);
      if (!mounted) return;
      if (stillActive) {
        setState(() {
          _alertId = storedId;
          _phase = (prefs.getBool(SosScreen._alertNobodyKey) ?? false) ? _SosPhase.nobody : _SosPhase.sent;
        });
        return;
      }
      await _clearStoredAlert();
    } else if (storedId != null) {
      unawaited(_clearStoredAlert());
    }
    if (!mounted) return;
    setState(() {
      _phase = seen ? _SosPhase.idle : _SosPhase.intro;
    });
  }

  /// True when the server still has an active SOS for this id. A missing or
  /// already-resolved row must not keep the "SOS sent" screen up — there is
  /// then nothing for I'm safe to clear.
  Future<bool> _alertStillActive(String id) async {
    try {
      final dynamic response = await ApiClient.get('/alerts/$id');
      if (response is Map &&
          response['type'] == 'sos' &&
          response['status'] == 'active') {
        return true;
      }
      return false;
    } on SessionExpiredException {
      return true;
    } on ApiException catch (e) {
      if (e.status == 404) return false;
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<void> _markIntroSeen() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_introKey, true);
  }

  Future<void> _clearStoredAlert() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(SosScreen._alertIdKey);
    await prefs.remove(SosScreen._alertAtKey);
    await prefs.remove(SosScreen._alertNobodyKey);
  }

  Future<String?> _storedAlertId() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? storedId = prefs.getString(SosScreen._alertIdKey);
    final int? sentAtMs = prefs.getInt(SosScreen._alertAtKey);
    if (storedId == null || storedId.isEmpty || sentAtMs == null) return null;
    if (DateTime.now().difference(
          DateTime.fromMillisecondsSinceEpoch(sentAtMs),
        ) >=
        _activeAlertTtl) {
      return null;
    }
    return storedId;
  }

  Future<void> _continueFromIntro() async {
    await _markIntroSeen();
    if (!mounted) return;
    setState(() => _phase = _SosPhase.idle);
  }

  bool get _smsConfigured =>
      widget.smsConfigured ?? ServerFeatures.instance.smsConfigured;

  Future<void> _openEmergencyContacts() async {
    await _markIntroSeen();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SafetyScreen()),
    );
    if (!mounted) return;
    setState(() => _phase = _SosPhase.idle);
  }

  void _startPractice() {
    _practice = true;
    _startCountdown();
  }

  void _startCountdown() {
    // Felt confirmation that the SOS is armed.
    unawaited(HapticFeedback.heavyImpact());
    _timer?.cancel();
    setState(() {
      _phase = _practice ? _SosPhase.practice : _SosPhase.countdown;
      _countdown = 10;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_countdown <= 1) {
        timer.cancel();
        _send();
      } else {
        setState(() => _countdown--);
      }
    });
  }

  void _send() {
    unawaited(HapticFeedback.vibrate());
    _timer?.cancel();
    if (_practice) {
      setState(() {
        _phase = _SosPhase.practiceDone;
        _practice = false;
      });
      return;
    }
    unawaited(_sendReal());
  }

  Future<void> _confirmAndSend() async {
    final bool confirmed = await confirmDialog(
      context,
      title: 'Send SOS?',
      message: _smsConfigured
          ? 'This alerts your circle and emergency contacts with your '
              'location. Use Practice if you only want to try the countdown.'
          : 'This alerts your circle with your location. Use Practice '
              'if you only want to try the countdown.',
      confirmLabel: 'Send SOS',
      destructive: true,
    );
    if (confirmed && mounted) {
      unawaited(_sendReal());
    }
  }

  Future<void> _sendReal() async {
    setState(() {
      _phase = _SosPhase.sending;
      _error = null;
      _noCircleReason = null;
    });
    try {
      final position = await LocationService.currentPosition();
      final Map<String, dynamic> body = <String, dynamic>{};
      if (position != null) {
        body['lat'] = position.latitude;
        body['lon'] = position.longitude;
      }
      _lat = position?.latitude;
      _lon = position?.longitude;
      // Private circles: the position is sealed on the phone right away, so it is
      // queued (encrypted) even when the server cannot be reached.
      unawaited(PrivateRuntime.instance.sealAlertPosition('sos', body['lat'] as double?, body['lon'] as double?));
      final String clientId = 'sos-${DateTime.now().microsecondsSinceEpoch}';
      final QueuedItem item = QueuedItem(
        id: clientId,
        kind: QueueKind.sos,
        method: 'POST',
        path: '/alerts/sos',
        body: <String, dynamic>{...body, 'client_id': clientId},
        meta: <String, dynamic>{if (body['lat'] != null) 'lat': body['lat'], if (body['lon'] != null) 'lon': body['lon']},
      );
      final Submitted result = await OfflineQueue.instance.submit(
        item,
        serverKnownDown: () => ServerReachability.instance.unreachable,
      );
      if (result.queued) {
        // Not delivered yet. Say so plainly, keep trying, and offer the phone's own SMS.
        LocationReporter.startSosBurst();
        unawaited(OfflineSync.refreshPending());
        if (!mounted) return;
        setState(() {
          _queuedSos = item;
          _phase = _SosPhase.queued;
          _practice = false;
        });
        return;
      }
      final dynamic response = result.response;
      final String? id = _alertIdFrom(response);
      if (id == null || id.isEmpty) {
        throw const ApiException(500, 'SOS sent, but no alert id came back.');
      }
      final bool nobody = nobodyTold(response);
      await SosScreen.remember(id, nobody: nobody);
      LocationReporter.startSosBurst();
      if (!mounted) return;
      setState(() {
        _alertId = id;
        _phase = nobody ? _SosPhase.nobody : _SosPhase.sent;
        _practice = false;
      });
    } on SessionExpiredException {
      return;
    } on ApiException catch (e) {
      if (!mounted) return;
      if (isNoCircleError(e)) {
        setState(() {
          _alertId = null;
          _noCircleReason = e.message;
          _phase = _SosPhase.nobody;
          _practice = false;
        });
        return;
      }
      if (e.status == 429) {
        final String? existing = _alertId ?? await _storedAlertId();
        if (!mounted) return;
        if (existing != null && await _alertStillActive(existing)) {
          final bool nobody = (await SharedPreferences.getInstance()).getBool(SosScreen._alertNobodyKey) ?? false;
          if (!mounted) return;
          setState(() {
            _alertId = existing;
            _error = _sendErrorMessage(e);
            _phase = nobody ? _SosPhase.nobody : _SosPhase.sent;
          });
          return;
        }
      }
      setState(() {
        _phase = _SosPhase.idle;
        _error = _sendErrorMessage(e);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _SosPhase.idle;
        _error = 'SOS was not sent. ${describeError(e).message} '
            'Try again, or call emergency services.';
      });
    }
  }

  String? _alertIdFrom(dynamic response) {
    if (response is Map) {
      final Object? id = response['id'];
      if (id is String && id.isNotEmpty) return id;
    }
    return null;
  }

  String _sendErrorMessage(ApiException e) {
    if (e.status == 429) {
      return 'An SOS was already sent recently. Wait a couple of minutes, '
          'or tap I\'m safe if that alert is still active. If you need help '
          'right now, call emergency services.';
    }
    return 'SOS was not sent. ${alertErrorMessage(e, action: 'send SOS')} '
        'You can try again, or call emergency services.';
  }

  void _cancel() {
    _timer?.cancel();
    setState(() {
      _phase = _practice ? _SosPhase.idle : _SosPhase.cancelled;
      _practice = false;
    });
  }

  Future<void> _imSafe() async {
    final String? id = _alertId;
    if (id == null || id.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'There\'s no SOS to resolve. Practice does not send an alert.',
          ),
        ),
      );
      return;
    }
    try {
      await ApiClient.post('/alerts/$id/resolve');
    } on SessionExpiredException {
      return;
    } on ApiException catch (e) {
      if (e.status == 404) {
        await _finishImSafe();
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
      return;
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Couldn\'t send I\'m safe. Try again.')),
      );
      return;
    }
    await _finishImSafe();
  }

  Future<void> _finishImSafe() async {
    await _clearStoredAlert();
    LocationReporter.stopSosBurst();
    if (!mounted) return;
    setState(() {
      _alertId = null;
      _phase = _SosPhase.resolved;
    });
  }

  void _reset() {
    _timer?.cancel();
    setState(() {
      _phase = _SosPhase.idle;
      _countdown = 10;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    switch (_phase) {
      case _SosPhase.loading:
        return _page(
          center: Semantics(
            label: 'Loading SOS',
            child: const DsSkeletonList(rows: 2, avatar: false),
          ),
        );
      case _SosPhase.intro:
        return _intro(c);
      case _SosPhase.idle:
      case _SosPhase.holding:
        final bool holding = _phase == _SosPhase.holding;
        // While the button is held the actions keep their room, so the button stays under the finger.
        Widget action(Widget child) => Visibility(
              visible: !holding,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: child,
            );
        return _page(
          actions: <Widget>[
            if (widget.dialer.available)
              action(EmergencyCallButton(
                key: const ValueKey<String>('sos-call-button'),
                dialer: widget.dialer,
                soft: true,
                onPressed: _callEmergency,
              )),
            action(DsPillButton.text(
              label: 'Practice SOS',
              height: 48,
              color: c.muted,
              onPressed: _startPractice,
            )),
          ],
          center: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (_error != null) ...<Widget>[
                action(ErrorNotice(_error!)),
                const SizedBox(height: 56),
              ],
              _SosButton(
                // Keyed: an error that appears or goes away above it must not end a hold in progress.
                key: const ValueKey<String>('sos-button-block'),
                holding: holding,
                onTap: _confirmAndSend,
                onHoldStart: () => setState(() => _phase = _SosPhase.holding),
                onHoldEnd: _startCountdown,
                onHoldCancel: () {
                  if (_phase == _SosPhase.holding) {
                    setState(() => _phase = _SosPhase.idle);
                  }
                },
              ),
              const SizedBox(height: 27),
              action(BodyText(
                _smsConfigured
                    ? 'Alerts your circle and emergency contacts. It does **not** call emergency services.'
                    : 'Alerts your circle. It does **not** call emergency services.',
                center: true,
                maxWidth: 300,
              )),
            ],
          ),
        );
      case _SosPhase.countdown:
        return _countdownPage('Sending SOS…');
      case _SosPhase.practice:
        return _countdownPage('Practice SOS…');
      case _SosPhase.sending:
        return _page(
          center: Semantics(
            liveRegion: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox(
                  width: 48,
                  height: 48,
                  child: CircularProgressIndicator(color: c.danger),
                ),
                const SizedBox(height: AppSpace.lg),
                Text(
                  'Sending SOS…',
                  textAlign: TextAlign.center,
                  style: AppType.title.copyWith(color: c.text),
                ),
              ],
            ),
          ),
        );
      case _SosPhase.sent:
        return AlertStatusBody(
          pageTitle: 'SOS',
          alertId: _alertId!,
          kind: AlertKind.sos,
          service: widget.alertService,
          dialer: widget.dialer,
          title: 'SOS sent',
          footer: <Widget>[
            if (_error != null) DsMessage(_error!, tone: DsTone.info, topGap: 0),
            DsPillButton(label: 'I\'m safe', height: 56, onPressed: _imSafe),
            DsPillButton(
              label: 'Done',
              style: DsPillStyle.tonal,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );
      case _SosPhase.nobody:
        return NobodyToldPage(
          pageTitle: 'SOS',
          reason: _noCircleReason,
          lat: _lat,
          lon: _lon,
          smsText: SosScreen.contactText,
          dialer: widget.dialer,
          footer: <Widget>[
            // Without a circle the server kept no alert, so there is nothing to resolve.
            if (_alertId != null)
              DsPillButton(label: 'I\'m safe', style: DsPillStyle.tonal, onPressed: _imSafe)
            else
              DsPillButton(label: 'Back', style: DsPillStyle.tonal, onPressed: _reset),
          ],
        );
      case _SosPhase.queued:
        // Under the words where the page has room for it, else with the buttons, so that it
        // never needs scrolling.
        final MediaQueryData media = MediaQuery.of(context);
        final bool roomy = media.size.height - media.padding.vertical >= 760 && media.textScaler.scale(10) <= 12;
        final bool small = media.textScaler.scale(10) > 12 || media.size.height < 560;
        final Widget cancel = DsPillButton.text(
          key: const ValueKey<String>('sos-cancel-queued'),
          label: 'I\'m safe, cancel this SOS',
          height: 48,
          color: c.muted,
          onPressed: _cancelQueued,
        );
        return _page(
          actions: <Widget>[
            DsPillButton(
              key: const ValueKey<String>('sos-retry-now'),
              label: 'Try again',
              style: DsPillStyle.danger,
              height: 64,
              radius: AppRadius.lg,
              fontSize: 18,
              onPressed: _retryQueuedNow,
            ),
            if (widget.dialer.available)
              EmergencyCallButton(
                key: const ValueKey<String>('sos-call-button'),
                dialer: widget.dialer,
                soft: true,
                onPressed: _callEmergency,
              ),
            if (buildSosSmsUri(_contacts) != null)
              DsPillButton.secondary(
                key: const ValueKey<String>('sos-sms-fallback'),
                label: 'Text my emergency contacts',
                onPressed: _textContacts,
              ),
            if (!roomy) cancel,
          ],
          // What the mockup does not draw stands under its words, which keep their place.
          lift: -150,
          center: CenterMessage(
            key: const ValueKey<String>('sos-queued'),
            icon: OrbIcons.warningW20,
            // Large text or a short window: the words matter more than the picture.
            iconBox: small ? 56 : 96,
            iconSize: small ? 28 : 48,
            color: c.dangerLink,
            fill: c.danger.withValues(alpha: 0.18),
            live: true,
            title: 'Your SOS was not sent',
            message: 'Your phone could not reach your server. Nobody in your circle has been alerted yet.',
            children: <Widget>[
              const BodyText(
                'Your SOS is saved on this phone and goes out by itself the moment the connection works.',
                center: true,
                maxWidth: 300,
                muted: true,
              ),
              if (roomy) cancel,
            ],
          ),
        );
      case _SosPhase.practiceDone:
        return _result(
          title: 'Practice complete',
          message: 'No alert was sent. You are ready to send a real SOS.',
          action: 'Done',
          onAction: _reset,
        );
      case _SosPhase.cancelled:
        return _result(
          icon: OrbIcons.infoDot,
          title: 'Cancelled',
          message: 'No SOS was sent.',
          action: 'Back',
          onAction: _reset,
        );
      case _SosPhase.resolved:
        return _result(
          title: 'You\'re safe',
          message: _smsConfigured
              ? 'Your circle and emergency contacts were told you\'re safe.'
              : 'Your circle was told you\'re safe.',
          action: 'Done',
          onAction: () => Navigator.of(context).pop(),
        );
    }
  }

  Widget _page({required Widget center, List<Widget> actions = const <Widget>[], double lift = -8}) =>
      CenteredScreen(title: 'SOS', backSize: 46, center: center, actions: actions, lift: lift, keepActions: true);

  Widget _countdownPage(String label) => _page(
        center: _Countdown(seconds: _countdown, onCancel: _cancel, label: label),
        actions: <Widget>[
          DsPillButton(
            label: 'Cancel',
            style: DsPillStyle.outlined,
            height: 56,
            semanticLabel: 'Cancel SOS',
            onPressed: _cancel,
          ),
        ],
      );

  Widget _result({
    IconData icon = OrbIcons.checkCircle,
    required String title,
    required String message,
    required String action,
    required VoidCallback onAction,
  }) =>
      _page(
        center: CenterMessage(icon: icon, live: true, title: title, message: message),
        actions: <Widget>[DsPillButton(label: action, height: 56, onPressed: onAction)],
      );

  /// First-run explainer. This is not a settings wizard: it tells the user
  /// what the red button actually does before they can fire it.
  Widget _intro(DsColors c) => _page(
        center: CenterMessage(
          icon: OrbIcons.warningW20,
          color: c.dangerLink,
          fill: c.danger.withValues(alpha: 0.18),
          title: 'How SOS works',
          message: _smsConfigured
              ? 'The red button sends a real alert to your circle and any '
                  'emergency contacts, with your location.'
              : 'The red button sends a real alert to your circle, with your location.',
          children: <Widget>[
            BodyText(
              _smsConfigured
                  ? 'Practice runs the countdown only: nobody is notified. '
                      'You add emergency contacts in the Safety tab.'
                  : 'Practice runs the countdown only: nobody is notified.',
              size: 15,
              center: true,
              maxWidth: 300,
            ),
          ],
        ),
        actions: <Widget>[
          if (_smsConfigured)
            DsPillButton(
              label: 'Add emergency contacts',
              height: 56,
              onPressed: _openEmergencyContacts,
            ),
          DsPillButton(
            label: 'Continue',
            style: _smsConfigured ? DsPillStyle.tonal : DsPillStyle.filled,
            height: _smsConfigured ? null : 56,
            onPressed: _continueFromIntro,
          ),
        ],
      );

  /// Opens the phone's own messaging app with the contacts and a ready SOS text.
  /// Works without any data connection; the person presses send.
  Future<void> _textContacts() async {
    final double? lat = (_queuedSos?.meta['lat'] as num?)?.toDouble();
    final double? lon = (_queuedSos?.meta['lon'] as num?)?.toDouble();
    final Uri? uri = buildSosSmsUri(_contacts, lat: lat, lon: lon);
    if (uri == null) return;
    final bool ok = await launchPersonUri(uri);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open your messages app. Text your contacts yourself.')),
      );
    }
  }

  Future<void> _retryQueuedNow() async {
    await ServerReachability.instance.probeNow();
    await OfflineSync.flushAll();
    if (!mounted || _phase != _SosPhase.queued) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Still no connection. Your SOS is saved and will keep trying.')),
    );
  }

  /// "I'm safe" before the SOS ever left the phone: nobody was alerted, so just remove it.
  Future<void> _cancelQueued() async {
    final QueuedItem? q = _queuedSos;
    if (q != null) await OfflineQueue.instance.remove(q.id);
    LocationReporter.stopSosBurst();
    unawaited(OfflineSync.refreshPending());
    if (!mounted) return;
    setState(() {
      _queuedSos = null;
      _phase = _SosPhase.cancelled;
    });
  }

  Future<void> _callEmergency() async {
    final bool ok = await widget.dialer.dial();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open the phone app. Dial your local emergency '
            'number yourself.',
          ),
        ),
      );
    }
  }
}

/// The large SOS button: tap to send, press-and-hold to arm discreetly.
/// Stay mounted while [holding] so release can start the countdown.
class _SosButton extends StatelessWidget {
  const _SosButton({
    super.key,
    required this.onTap,
    required this.onHoldStart,
    required this.onHoldEnd,
    required this.onHoldCancel,
    this.holding = false,
  });

  final VoidCallback onTap;
  final VoidCallback onHoldStart;
  final VoidCallback onHoldEnd;
  final VoidCallback onHoldCancel;
  final bool holding;

  static const double _size = 228;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    // Very large text needs the room for its words; the halo then keeps clear of the title.
    final bool large = MediaQuery.textScalerOf(context).scale(10) > 14;
    final double k = large ? 0.74 : 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        if (large) const SizedBox(height: AppSpace.xxl),
        Semantics(
          button: true,
          label: holding
              ? 'SOS armed. Release to start the countdown.'
              : 'SOS. Tap to send a real alert. Press and hold to arm quietly.',
          onTap: holding ? null : onTap,
          excludeSemantics: true,
          child: GestureDetector(
            key: const ValueKey<String>('sos-send-button'),
            behavior: HitTestBehavior.opaque,
            onTap: holding ? null : onTap,
            onLongPressStart: (_) => onHoldStart(),
            onLongPressEnd: (_) => onHoldEnd(),
            onLongPressCancel: onHoldCancel,
            child: Container(
              width: _size * k,
              height: _size * k,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.danger,
                border: Border.all(color: const Color(0xFFFAFAFA), width: 4),
                boxShadow: <BoxShadow>[
                  BoxShadow(color: c.danger.withValues(alpha: 0.18), spreadRadius: 18 * k),
                  BoxShadow(color: c.danger.withValues(alpha: 0.08), spreadRadius: 40 * k),
                ],
              ),
              child: holding
                  ? const SizedBox(
                      width: 48,
                      height: 48,
                      child: CircularProgressIndicator(color: Colors.white),
                    )
                  : Text(
                      'SOS',
                      textAlign: TextAlign.center,
                      // The disc does not grow with the text, so neither do its letters.
                      textScaler: TextScaler.noScaling,
                      style: AppType.rootTitle.copyWith(fontSize: 52 * k, height: 1, color: Colors.white),
                    ),
            ),
          ),
        ),
        SizedBox(height: 46 * k),
        Text(
          holding ? 'Keep holding… release to start the countdown' : 'Tap to send',
          textAlign: TextAlign.center,
          style: AppType.headline.copyWith(height: AppType.normalLine, fontWeight: FontWeight.w600, color: c.text),
        ),
        const SizedBox(height: AppSpace.xs),
        Text(
          holding ? '' : 'Press and hold to arm quietly',
          textAlign: TextAlign.center,
          style: AppType.text.copyWith(height: AppType.normalLine, color: c.muted),
        ),
      ],
    );
  }
}

class _Countdown extends StatelessWidget {
  const _Countdown({
    required this.seconds,
    required this.onCancel,
    required this.label,
  });

  final int seconds;
  final VoidCallback onCancel;
  final String label;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          label: '$label $seconds seconds',
          excludeSemantics: true,
          child: CountdownDisc(seconds: seconds),
        ),
        const SizedBox(height: 44),
        Text(
          label,
          textAlign: TextAlign.center,
          style: AppType.title.copyWith(color: c.text),
        ),
        const SizedBox(height: AppSpace.xxxl),
        _SlideToCancel(onCancel: onCancel),
      ],
    );
  }
}

/// A "slide to cancel" control: drag the thumb **left** to cancel. A plain
/// Cancel button sits under it for people who cannot drag.
class _SlideToCancel extends StatefulWidget {
  const _SlideToCancel({required this.onCancel});

  final VoidCallback onCancel;

  @override
  State<_SlideToCancel> createState() => _SlideToCancelState();
}

class _SlideToCancelState extends State<_SlideToCancel> {
  static const double _maxTrack = 320;
  static const double _thumbSize = 48;

  double _drag = 0; // 0..1 (0 = right, 1 = fully slid left)

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final double track = box.maxWidth.isFinite
            ? box.maxWidth.clamp(_thumbSize * 3, _maxTrack).toDouble()
            : _maxTrack;
        final double maxTravel = track - _thumbSize - 8;
        return Center(
          child: Semantics(
            label: 'Slide left to cancel',
            onTap: widget.onCancel,
            excludeSemantics: true,
            child: GestureDetector(
              onHorizontalDragUpdate: (DragUpdateDetails details) {
                setState(() {
                  // Swipe LEFT (negative dx) advances the slider.
                  _drag = (_drag - details.delta.dx / maxTravel).clamp(
                    0.0,
                    1.0,
                  );
                });
                if (_drag >= 1.0) widget.onCancel();
              },
              child: Container(
                width: track,
                height: 56,
                decoration: BoxDecoration(
                  color: c.card,
                  border: Border.all(color: c.borderStrong),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Stack(
                  children: <Widget>[
                    Center(
                      child: Text(
                        'Slide to Cancel',
                        style: AppType.body.copyWith(color: c.muted),
                      ),
                    ),
                    Positioned(
                      // Thumb starts on the right and moves left.
                      left: 3 + maxTravel * (1 - _drag),
                      top: 3,
                      child: Container(
                        width: _thumbSize,
                        height: _thumbSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.danger,
                        ),
                        child: const Icon(OrbIcons.back, size: 20, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
