import 'package:flutter/material.dart';

import '../models/alert.dart';
import '../services/alert_service.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/safety_kit.dart';

export '../widgets/safety_kit.dart' show formatAlertTime;

/// Recipient-side alert screen: who sent what, and an idempotent
/// Acknowledge button. Opened from live alert frames, the history list, or
/// when the app resumes with an active alert from someone else.
class AlertReceivedScreen extends StatefulWidget {
  const AlertReceivedScreen({
    super.key,
    required this.alert,
    this.service = const AlertService(),
    this.dialer = const EmergencyDialer(),
    this.onOpenMap,
  });

  final AlertSummary alert;
  final AlertService service;
  final EmergencyDialer dialer;
  final VoidCallback? onOpenMap;

  @override
  State<AlertReceivedScreen> createState() => _AlertReceivedScreenState();
}

class _AlertReceivedScreenState extends State<AlertReceivedScreen> {
  bool _busy = false;
  late DateTime? _ackedAt = widget.alert.acknowledgedAt;
  String? _error;

  Future<void> _ack() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final DateTime? at = await widget.service.acknowledge(widget.alert.id);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _ackedAt = at ?? DateTime.now();
      });
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = alertErrorMessage(e, action: 'acknowledge');
      });
    }
  }

  /// "you acknowledged this today 9:04 am": the day word in the middle of a sentence.
  static String _inSentence(String time) =>
      time.startsWith('Today') || time.startsWith('Yesterday') ? time.replaceRange(0, 1, time[0].toLowerCase()) : time;

  @override
  Widget build(BuildContext context) {
    final AlertSummary a = widget.alert;
    final DsColors c = DsColors.of(context);
    final bool urgent = a.kind == AlertKind.sos && a.isActive;
    final String headline = switch (a.kind) {
      AlertKind.sos => '${a.senderName} sent an SOS',
      AlertKind.help => '${a.senderName} asked for help',
      AlertKind.checkIn => '${a.senderName} checked in',
      AlertKind.bubbleCreated ||
      AlertKind.bubbleEntered ||
      AlertKind.bubbleLeft =>
        alertKindLabel(a.kind),
      AlertKind.unknown => 'Alert from ${a.senderName}',
    };
    return DsScreen(
      title: alertKindLabel(a.kind),
      notice: _error == null ? null : ErrorNotice(_error!),
      actions: <Widget>[
        if (_ackedAt == null)
          KeyedSubtree(
            key: const ValueKey<String>('ack-button'),
            child: DsBusyButton(
              label: 'Acknowledge',
              icon: OrbIcons.checkW20,
              height: 56,
              busy: _busy,
              onPressed: _busy ? null : _ack,
            ),
          ),
        if (widget.dialer.available)
          DsPillButton(
            label: 'Call emergency services',
            icon: OrbIcons.callW20,
            style: urgent ? DsPillStyle.danger : DsPillStyle.outlined,
            height: urgent ? 56 : null,
            onPressed: widget.dialer.dial,
          ),
        if (widget.onOpenMap != null)
          DsPillButton(
            label: 'Open the map',
            icon: OrbIcons.map,
            style: DsPillStyle.tonal,
            onPressed: widget.onOpenMap,
          ),
      ],
      children: <Widget>[
        Semantics(
          container: true,
          header: true,
          liveRegion: true,
          child: _hero(c, a, headline, urgent),
        ),
        if (urgent)
          SafetyNotice(
            title: 'Orbitly does not contact emergency services.',
            text: 'If you think ${a.senderName} is in danger, call emergency services yourself.',
          ),
        if (_ackedAt == null)
          BodyText('Acknowledge so ${a.senderName} can see that you got this.')
        else
          Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(OrbIcons.checkCircle, size: 20, color: c.infoAccent),
                const SizedBox(width: AppSpace.s10),
                Expanded(
                  child: BodyText(
                    'You acknowledged this ${_inSentence(formatAlertTime(_ackedAt!))}. '
                    '${a.senderName} can see that you did.',
                    key: const ValueKey<String>('ack-confirmation'),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Who, what and when. Red only for an SOS that is still active.
  Widget _hero(DsColors c, AlertSummary a, String headline, bool urgent) {
    final (IconData glyph, Color fill, Color ink) = switch (a.kind) {
      AlertKind.sos => (OrbIcons.warningW22, c.danger, Colors.white),
      AlertKind.help => (OrbIcons.megaphoneW20, DsColors.warningButton, DsColors.onWarningButton),
      AlertKind.checkIn => (OrbIcons.pin, c.accent, c.onAccent),
      _ => (OrbIcons.bell, c.raised, c.text),
    };
    final Color ground = urgent ? c.dangerSoft : c.card;
    final TextStyle line = AppType.text.copyWith(height: AppType.normalLine, color: urgent ? c.dangerText : c.muted);
    return DsCard(
      radius: AppRadius.card,
      tone: urgent ? DsCardTone.danger : DsCardTone.normal,
      color: ground,
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl, vertical: AppSpace.xxl),
      child: Column(
        children: <Widget>[
          Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              DsAvatar(name: a.senderName, id: a.userId, size: 72, fontSize: 28),
              Positioned(
                right: -8,
                bottom: -6,
                child: Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: fill,
                    border: Border.all(color: ground, width: 3),
                  ),
                  child: Icon(glyph, size: 15, color: ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.s14),
          Text(
            headline,
            textAlign: TextAlign.center,
            style: AppType.rootTitle.copyWith(height: 1.2, color: c.text),
          ),
          const SizedBox(height: AppSpace.s14),
          Wrap(
            spacing: AppSpace.s10,
            runSpacing: AppSpace.xs,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(formatAlertTime(a.createdAt), style: line),
              if (urgent)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.s10, vertical: AppSpace.xs),
                  decoration: BoxDecoration(color: c.danger, borderRadius: BorderRadius.circular(AppRadius.pill)),
                  child: Text(
                    'Active',
                    style: AppType.helper.copyWith(
                      height: AppType.normalLine,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                )
              else
                ToneChip(
                  a.isActive ? 'Active' : 'Resolved',
                  tone: a.isActive ? DsNoticeTone.warning : DsNoticeTone.neutral,
                ),
            ],
          ),
          if (a.note.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpace.s14),
            Text(
              '"${a.note}"',
              textAlign: TextAlign.center,
              style: AppType.headline.copyWith(color: c.text),
            ),
          ],
        ],
      ),
    );
  }
}
