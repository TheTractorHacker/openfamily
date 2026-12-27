import 'dart:async';
import 'package:flutter/material.dart';

import '../models/alert.dart';
import '../services/alert_reach.dart';
import '../services/alert_service.dart';
import '../services/api_client.dart';
import '../services/e2ee/private_runtime.dart';
import '../services/offline/offline_queue.dart';
import '../services/offline/queued_alert_outcome.dart';
import '../services/offline/offline_sync.dart';
import '../services/offline/server_reachability.dart';
import 'alert_status_screen.dart';
import '../services/location_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/nobody_told.dart';
import '../widgets/safety_kit.dart';

/// The Help Alert flow, reached from the map's `+` action sheet.
///
/// Sends a non-emergency help request to the family (distinct from SOS —
/// emergency contacts are not notified).
class HelpAlertScreen extends StatefulWidget {
  const HelpAlertScreen({super.key});

  /// The first words of a text to the emergency contacts when nobody could be told.
  static const String contactText = 'I need some help. It is not an emergency.';

  @override
  State<HelpAlertScreen> createState() => _HelpAlertScreenState();
}

class _HelpAlertScreenState extends State<HelpAlertScreen> {
  bool _sent = false;
  String? _alertId;

  /// Nobody can get this alert; [_noCircleReason] is the server's sentence when it refused it for that.
  bool _nobody = false;
  String? _noCircleReason;
  bool _sending = false;
  String? _error;

  /// Saved on this phone because the server cannot be reached; it goes out by itself.
  bool _queued = false;

  /// The notices under the card; brought into view when the alert did not go out.
  final GlobalKey _outcome = GlobalKey();
  double? _lat;
  double? _lon;
  String? _clientId;

  @override
  void initState() {
    super.initState();
    OfflineQueue.instance.onDelivered.add(_onQueueDelivered);
    OfflineQueue.instance.onRejected.add(_onQueueRejected);
    QueuedAlertOutcome.screens.add(_shows);
    _loadLocation();
  }

  @override
  void dispose() {
    OfflineQueue.instance.onDelivered.remove(_onQueueDelivered);
    OfflineQueue.instance.onRejected.remove(_onQueueRejected);
    QueuedAlertOutcome.screens.remove(_shows);
    super.dispose();
  }

  bool _shows(QueuedItem item) => item.id == _clientId;

  /// The saved alert went out while this page is still open: show how it ended.
  void _onQueueDelivered(QueuedItem item, dynamic response) {
    if (item.id == _clientId && mounted) setState(() => _delivered(response));
  }

  void _onQueueRejected(QueuedItem item, String reason, Object? error) {
    if (item.id != _clientId || !mounted) return;
    setState(() => _refused(error ?? reason));
    if (!_nobody) _showOutcome();
  }

  void _delivered(dynamic response) {
    if (response is Map && response['id'] is String) _alertId = response['id'] as String;
    _nobody = nobodyTold(response);
    _sent = true;
    _sending = false;
    _queued = false;
  }

  void _refused(Object e) {
    _sending = false;
    _queued = false;
    if (isNoCircleError(e)) {
      _nobody = true;
      _noCircleReason = (e as ApiException).message;
    } else {
      _error = 'Not sent. ${alertErrorMessage(e)}';
    }
  }

  Future<void> _loadLocation() async {
    final position = await LocationService.currentPosition();
    if (!mounted || position == null) return;
    setState(() {
      _lat = position.latitude;
      _lon = position.longitude;
    });
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> body = <String, dynamic>{};
      if (_lat != null && _lon != null) {
        body['lat'] = _lat;
        body['lon'] = _lon;
      }
      // One id per screen: pressing again after "saved" can never create a second alert.
      _clientId ??= 'help-${DateTime.now().microsecondsSinceEpoch}';
      unawaited(PrivateRuntime.instance.sealAlertPosition('help', body['lat'] as double?, body['lon'] as double?));
      final Submitted result = await OfflineQueue.instance.submit(
        QueuedItem(
          id: _clientId!,
          kind: QueueKind.checkin,
          method: 'POST',
          path: '/alerts/help',
          body: <String, dynamic>{...body, 'client_id': _clientId},
        ),
        serverKnownDown: () => ServerReachability.instance.unreachable,
      );
      if (result.queued) {
        unawaited(OfflineSync.refreshPending());
        if (!mounted) return;
        setState(() {
          _sending = false;
          _queued = true;
        });
        _showOutcome();
        return;
      }
      if (!mounted) return;
      setState(() => _delivered(result.response));
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() => _refused(e));
      if (!_nobody) _showOutcome();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_nobody) {
      return NobodyToldPage(
        pageTitle: 'Help alert',
        reason: _noCircleReason,
        lat: _lat,
        lon: _lon,
        smsText: HelpAlertScreen.contactText,
        footer: <Widget>[
          DsPillButton(label: 'Done', style: DsPillStyle.tonal, onPressed: () => Navigator.of(context).pop()),
        ],
      );
    }
    if (_sent && _alertId != null) {
      return AlertStatusBody(
        pageTitle: 'Help alert',
        alertId: _alertId!,
        kind: AlertKind.help,
        title: 'Help alert sent',
        footer: <Widget>[
          DsPillButton(
            label: 'Done',
            style: DsPillStyle.tonal,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    }
    if (_sent) return _buildSent();
    return _buildForm();
  }

  /// On a short screen, or with large text, "Not sent" would otherwise appear under the fold.
  void _showOutcome() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final BuildContext? c = _outcome.currentContext;
        if (c == null || !c.mounted) return;
        unawaited(Scrollable.ensureVisible(c,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd, duration: const Duration(milliseconds: 200)));
      });

  Widget _buildForm() {
    final DsColors c = DsColors.of(context);
    return DsScreen(
      title: 'Help alert',
      actions: <Widget>[
        DsBusyButton(
          label: 'Send help alert',
          icon: OrbIcons.megaphoneW20,
          height: 56,
          busy: _sending,
          onPressed: _sending ? null : _send,
        ),
      ],
      children: <Widget>[
        DsCard(
          radius: AppRadius.card,
          padding: const EdgeInsets.all(AppSpace.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const DsIconTile(OrbIcons.megaphone, size: 56, tone: DsTileTone.warning),
              const SizedBox(height: AppSpace.s14),
              Semantics(
                header: true,
                child: Text(
                  'Ask your circle for help',
                  style: AppType.title.copyWith(height: AppType.normalLine, color: c.text),
                ),
              ),
              const SizedBox(height: AppSpace.s14),
              const BodyText('For when you need a hand but it is not an emergency.'),
              const SizedBox(height: AppSpace.s14),
              _fact(OrbIcons.bell, c.accentInk, 'Everyone in your circle gets a notification.'),
              const SizedBox(height: AppSpace.s14),
              _fact(OrbIcons.pin, c.accentInk, 'They can see where you are.'),
              const SizedBox(height: AppSpace.s14),
              _fact(OrbIcons.closeW18, c.warningAccent,
                  'Emergency contacts are **not** texted, and emergency services are **not** contacted.'),
            ],
          ),
        ),
        if (_queued) ...<Widget>[
          const SafetyNotice(
            icon: OrbIcons.clock,
            live: true,
            title: 'Not sent yet',
            text: 'Your phone cannot reach the server. The help alert is saved on this phone and goes out by '
                'itself when the connection is back.',
          ),
          SafetyNotice(
            key: _outcome,
            tone: DsNoticeTone.danger,
            icon: OrbIcons.call,
            text: '**For an emergency, call emergency services.**',
          ),
        ] else
          const SafetyNotice(
            tone: DsNoticeTone.danger,
            text: '**For a real emergency, use SOS instead.**',
          ),
        if (_error != null) KeyedSubtree(key: _queued ? null : _outcome, child: ErrorNotice(_error!)),
      ],
    );
  }

  static Widget _fact(IconData icon, Color color, String text) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 20, color: color),
          const SizedBox(width: AppSpace.md),
          Expanded(child: BodyText(text)),
        ],
      );

  Widget _buildSent() {
    return CenteredScreen(
      title: 'Help alert',
      showBack: false,
      actions: <Widget>[
        DsPillButton(label: 'Done', height: 56, onPressed: () => Navigator.of(context).pop()),
      ],
      center: const CenterMessage(
        icon: OrbIcons.checkCircle,
        live: true,
        title: 'Help alert sent',
        message: kFamilyNotifiedLine,
      ),
    );
  }
}
