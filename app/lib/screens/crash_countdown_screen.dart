import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/emergency_contact.dart';
import '../services/alert_reach.dart';
import '../services/alert_service.dart';
import '../services/api_client.dart';
import '../services/driving/crash_pending.dart';
import '../services/person_launcher.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/nobody_told.dart';
import '../widgets/safety_kit.dart';
import 'alert_status_screen.dart' show EmergencyCallButton;

/// Full-screen "Are you OK?" prompt shown after a probable crash. Counts down
/// (30 s); "I'm OK" cancels, "I need help" sends right away, and when the
/// countdown ends the circle is alerted. After the alert went out a "False
/// alarm" button tells the circle so. Never contacts emergency services.
class CrashCountdownScreen extends StatefulWidget {
  const CrashCountdownScreen({
    super.key,
    this.send,
    this.markStatus,
    this.sendHelp,
    this.now,
    this.haptics = true,
    this.dialer = const EmergencyDialer(),
    this.loadContacts,
    this.launcher,
  });

  /// Test seams. Defaults use the signed-in account session.
  final Future<CrashSent?> Function(CrashPending crash)? send;
  final Future<void> Function(String crashId, String status)? markStatus;

  /// Returns the server's answer to the help alert.
  final Future<Object?> Function(CrashPending crash)? sendHelp;
  final int Function()? now;
  final bool haptics;
  final EmergencyDialer dialer;
  final Future<List<EmergencyContact>> Function()? loadContacts;
  final UriLauncher? launcher;

  @override
  State<CrashCountdownScreen> createState() => _CrashCountdownScreenState();
}

class _CrashCountdownScreenState extends State<CrashCountdownScreen> {
  CrashPending? _crash;
  Timer? _timer;
  bool _sending = false;
  int _lastAttempt = 0;
  int _ticks = 0;
  String? _error;

  /// "I need help" also sends a help alert, which can reach people the crash alert does not.
  bool _helpReached = false;

  /// Runs while "Close and mark me okay" does not answer yet. That button takes the place of
  /// "I need help" the moment the alert is out, maybe under a finger that is still tapping for
  /// help; a touch meant for the old button must not tell the circle that all is well.
  Timer? _closeGuard;

  /// Null until the crash is loaded. A page that opens on an alert already sent never showed
  /// "I need help", so nothing has to be guarded there.
  bool? _wasSent;

  int get _now => (widget.now ?? () => DateTime.now().millisecondsSinceEpoch)();

  @override
  void initState() {
    super.initState();
    _tick();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _closeGuard?.cancel();
    super.dispose();
  }

  void _show(CrashPending c) {
    final bool sent = c.phase(_now) == CrashPhase.sent;
    if (sent && _wasSent == false) _guardClose();
    _wasSent = sent;
    setState(() => _crash = c);
  }

  void _guardClose() {
    _closeGuard?.cancel();
    _closeGuard = Timer(const Duration(seconds: 2), () {});
  }

  void _close() {
    if (_closeGuard?.isActive ?? false) {
      // Still tapping: wait until the taps stop.
      _guardClose();
      return;
    }
    _mark('ok');
  }

  Future<void> _tick() async {
    final CrashPending? c = await CrashPendingStore.load();
    if (!mounted) return;
    if (c == null || c.cancelled) {
      _timer?.cancel();
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      return;
    }
    _show(c);
    _ticks++;
    final int now = _now;
    final CrashPhase phase = c.phase(now);
    if (phase == CrashPhase.counting && widget.haptics && _ticks.isEven) {
      HapticFeedback.heavyImpact();
      if (_ticks % 4 == 0) SystemSound.play(SystemSoundType.alert);
    }
    if (phase == CrashPhase.sending) await _deliver(c, now);
  }

  Future<void> _deliver(CrashPending c, int now) async {
    // The background service normally sends; this is the backstop when it
    // cannot (killed while the screen is open). The server de-duplicates on
    // the crash time, so both sending is harmless.
    if (_sending || now - _lastAttempt < 10000) return;
    _sending = true;
    _lastAttempt = now;
    try {
      final CrashSent? sent = await (widget.send ?? _defaultSend)(c);
      if (sent != null) await CrashPendingStore.markSent(sent);
      if (mounted) setState(() => _error = null);
    } on SessionExpiredException {
      // Handled by the app's session gate.
    } catch (_) {
      if (mounted) {
        setState(() => _error = "Couldn't reach the server. Retrying.");
      }
    } finally {
      _sending = false;
    }
  }

  static Future<CrashSent?> _defaultSend(CrashPending c) async =>
      CrashSent.tryParse(await ApiClient.post('/crash-alerts', body: c.toRequestBody()));

  Future<void> _ok() async {
    await CrashPendingStore.cancel();
    if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  Future<void> _help() async {
    final CrashPending? c = await CrashPendingStore.requestHelp();
    if (c == null) return;
    try {
      // Goes through the normal help-alert pipeline too, so it shows in the
      // alerts history for the whole circle.
      final Object? answer = await (widget.sendHelp ?? _defaultHelp)(c);
      _helpReached = (alertRecipients(answer) ?? 0) > 0;
    } catch (_) {}
    if (mounted) _show(c);
  }

  static Future<Object?> _defaultHelp(CrashPending c) async {
    return ApiClient.post('/alerts/help', body: <String, dynamic>{
      if (c.lat != null) 'lat': c.lat,
      if (c.lon != null) 'lon': c.lon,
      'note': 'Possible crash detected by their phone',
    });
  }

  Future<void> _mark(String status) async {
    final String? id = _crash?.sentId;
    if (id != null) {
      try {
        final Future<void> Function(String, String) m =
            widget.markStatus ?? _defaultMark;
        await m(id, status);
      } catch (_) {}
    }
    await CrashPendingStore.clear();
    if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  static Future<void> _defaultMark(String id, String status) async {
    await ApiClient.post('/crashes/$id/status',
        body: <String, dynamic>{'status': status});
  }

  @override
  Widget build(BuildContext context) {
    final CrashPending? c = _crash;
    final CrashPhase phase = c?.phase(_now) ?? CrashPhase.counting;
    final bool sent = phase == CrashPhase.sent;
    final bool sending = phase == CrashPhase.sending;
    final bool nobody = sent && c!.nobodyTold && !_helpReached;
    final int left = c?.secondsLeft(_now) ?? CrashPending.countdown.inSeconds;
    return PopScope(
      canPop: false,
      child: CenteredScreen(
        title: 'Crash check',
        header: const SizedBox.shrink(),
        // The empty header still takes its gap.
        lift: AppSpace.md,
        // The countdown does not wait for anyone to scroll.
        keepActions: true,
        minCenter: 100,
        center: sent ? _sentWords(nobody) : _questionWords(sending, left),
        actions: nobody
            ? <Widget>[
                EmergencyCallButton(dialer: widget.dialer, onPressed: _callEmergency),
                EmergencyContactOffers(
                  smsText: 'I may have been in a crash and need help.',
                  lat: c.lat,
                  lon: c.lon,
                  loadContacts: widget.loadContacts,
                  launcher: widget.launcher,
                ),
                DsPillButton.text(
                  key: const Key('crash-close'),
                  label: 'Close and mark me okay',
                  height: 48,
                  onPressed: _close,
                ),
              ]
            : sent
            ? <Widget>[
                DsPillButton(
                  key: const Key('crash-false-alarm'),
                  label: 'False alarm, I am fine',
                  height: 64,
                  fontSize: 18,
                  onPressed: () => _mark('false_alarm'),
                ),
                DsPillButton.secondary(
                  key: const Key('crash-close'),
                  label: 'Close and mark me okay',
                  height: 56,
                  onPressed: _close,
                ),
              ]
            : <Widget>[
                DsPillButton(
                  key: const Key('crash-ok'),
                  label: "I'm OK",
                  height: 72,
                  fontSize: 22,
                  onPressed: _ok,
                ),
                DsPillButton(
                  key: const Key('crash-help'),
                  label: 'I need help',
                  style: DsPillStyle.danger,
                  height: 60,
                  fontSize: 18,
                  onPressed: sending ? null : _help,
                ),
              ],
      ),
    );
  }

  Widget _title(String text) => Semantics(
        header: true,
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: AppType.rootTitle.copyWith(fontSize: 36, height: 1.1, color: DsColors.of(context).text),
        ),
      );

  Widget _questionWords(bool sending, int left) {
    // A short window or larger text: a smaller disc, so what the timer does stays in view.
    final bool tight = MediaQuery.sizeOf(context).height < 780 || MediaQuery.textScalerOf(context).scale(10) > 11.5;
    final double space = tight ? 26 : 44;
    final double disc = tight ? 132 : 200;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(OrbIcons.car, size: 44, color: DsColors.of(context).dangerLink),
        const SizedBox(height: 18),
        _title(sending ? 'Alerting your circle' : 'Are you OK?'),
        // The notice under the disc says so when it is not getting through.
        if (_error == null || !sending) ...<Widget>[
          const SizedBox(height: 18),
          BodyText(
            sending ? 'Sending the alert now.' : 'Your phone felt a hard impact and a sudden stop.',
            size: 16,
            center: true,
            maxWidth: 310,
          ),
        ],
        SizedBox(height: space),
        if (sending)
          CountdownDisc(seconds: null, size: disc)
        else
          Semantics(
            liveRegion: true,
            label: '$left seconds left',
            excludeSemantics: true,
            child: CountdownDisc(seconds: left, size: disc),
          ),
        SizedBox(height: space),
        if (_error != null) ...<Widget>[ErrorNotice(_error!), const SizedBox(height: AppSpace.md)],
        Column(
          children: <Widget>[
            if (!sending)
              BodyText(
                '**Your circle is alerted when the timer ends.**',
                size: 15,
                center: true,
                maxWidth: 320,
                boldColor: DsColors.of(context).text,
              ),
            const BodyText('Emergency services are **not** contacted.', size: 15, center: true, maxWidth: 320),
          ],
        ),
      ],
    );
  }

  Future<void> _callEmergency() async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    if (!await widget.dialer.dial()) {
      messenger.showSnackBar(const SnackBar(
        content: Text('Could not open the phone app. Dial your local emergency number yourself.'),
      ));
    }
  }

  Widget _sentWords(bool nobody) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 104,
            height: 104,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: nobody ? c.danger.withValues(alpha: 0.18) : c.accentSoft,
            ),
            child: Icon(
              nobody ? OrbIcons.warningW20 : OrbIcons.checkCircle,
              size: 56,
              color: nobody ? c.dangerLink : c.accentInk,
            ),
          ),
          const SizedBox(height: 18),
          _title(nobody ? NobodyToldPage.title : 'Alert sent'),
          const SizedBox(height: 18),
          BodyText(
            nobody
                ? 'There is nobody in your circles who can get the crash alert right now.'
                : 'Your circle was told about a possible crash.',
            size: 16,
            center: true,
            maxWidth: 310,
          ),
          const SizedBox(height: 18),
          const SafetyNotice(
            icon: OrbIcons.warning,
            text: '**Emergency services were NOT contacted.** Call your local emergency number if you need them.',
          ),
          if (_error != null) ...<Widget>[const SizedBox(height: 18), ErrorNotice(_error!)],
        ],
      ),
    );
  }
}
