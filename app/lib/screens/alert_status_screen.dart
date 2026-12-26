import 'dart:async';

import 'package:flutter/material.dart';

import '../models/alert.dart';
import '../services/alert_service.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/safety_kit.dart';

/// Icon + colour for a delivery state. The words next to it always name the state, so the
/// meaning never depends on the colour.
({IconData icon, Color color}) deliveryStateStyle(
    BuildContext context, DeliveryState s) {
  final DsColors c = DsColors.of(context);
  switch (s) {
    case DeliveryState.queued:
      return (icon: OrbIcons.clock, color: c.muted);
    case DeliveryState.sent:
      return (icon: OrbIcons.checkW20, color: c.warningAccent);
    case DeliveryState.delivered:
      return (icon: OrbIcons.checkCircleW20, color: c.accentInk);
    case DeliveryState.failed:
      return (icon: OrbIcons.warningW20, color: c.dangerLink);
    case DeliveryState.acknowledged:
      return (icon: OrbIcons.checkCircleW20, color: c.infoAccent);
  }
}

/// Sender-side status screen for an alert that was just sent (or opened from
/// history): states the truth about who was told and how, and keeps
/// recipient delivery states current.
class AlertStatusScreen extends StatelessWidget {
  const AlertStatusScreen({
    super.key,
    required this.alertId,
    this.kind = AlertKind.unknown,
    this.service = const AlertService(),
    this.dialer = const EmergencyDialer(),
    this.pollInterval = const Duration(seconds: 4),
  });

  final String alertId;
  final AlertKind kind;
  final AlertService service;
  final EmergencyDialer dialer;
  final Duration pollInterval;

  @override
  Widget build(BuildContext context) {
    return AlertStatusBody(
      pageTitle: '${alertKindLabel(kind)} status',
      alertId: alertId,
      kind: kind,
      service: service,
      dialer: dialer,
      pollInterval: pollInterval,
      footer: <Widget>[
        DsPillButton(
          label: 'Done',
          style: DsPillStyle.tonal,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
  }
}

/// The whole status page, also shown by the send flows once an alert is out. Polls while any delivery
/// is still expected to change, and refreshes on `alert_ack` WebSocket frames.
class AlertStatusBody extends StatefulWidget {
  const AlertStatusBody({
    super.key,
    required this.alertId,
    this.kind = AlertKind.unknown,
    this.service = const AlertService(),
    this.dialer = const EmergencyDialer(),
    this.pollInterval = const Duration(seconds: 4),
    this.footer = const <Widget>[],
    this.title,
    this.pageTitle,
  });

  final String alertId;
  final AlertKind kind;
  final AlertService service;
  final EmergencyDialer dialer;
  final Duration pollInterval;

  /// The buttons at the bottom of the page.
  final List<Widget> footer;

  /// Heading of the content ("SOS sent").
  final String? title;

  /// Title next to the back button.
  final String? pageTitle;

  @override
  State<AlertStatusBody> createState() => _AlertStatusBodyState();
}

class _AlertStatusBodyState extends State<AlertStatusBody> {
  static const int _maxPolls = 45;

  AlertDetail? _detail;
  String? _error;
  bool _loading = true;
  bool _revoking = false;
  bool _revoked = false;
  int _polls = 0;
  Timer? _timer;
  StreamSubscription<Map<String, dynamic>>? _ackSub;

  @override
  void initState() {
    super.initState();
    _ackSub = AlertEvents.acks.listen((Map<String, dynamic> f) {
      if (f['alert_id'] == widget.alertId) _refresh();
    });
    _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ackSub?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    _timer?.cancel();
    try {
      final AlertDetail d = await widget.service.detail(widget.alertId);
      if (!mounted) return;
      setState(() {
        _detail = d;
        _error = null;
        _loading = false;
      });
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = alertErrorMessage(e, action: 'check delivery');
        _loading = false;
      });
    }
    if (!mounted) return;
    final AlertDetail? d = _detail;
    final bool keepGoing = _polls < _maxPolls && (d == null || !d.isSettled);
    if (keepGoing) {
      _polls++;
      _timer = Timer(widget.pollInterval, _refresh);
    }
  }

  Future<void> _retry() async {
    setState(() {
      _loading = _detail == null;
      _polls = 0;
    });
    await _refresh();
  }

  Future<void> _revoke() async {
    final bool ok = await confirmDialog(
      context,
      title: 'Turn off location link?',
      message: 'The link in text messages to your emergency contacts stops '
          'working right away. They will no longer see your last known '
          'position through it.',
      confirmLabel: 'Turn off',
      cancelLabel: 'Keep link',
    );
    if (!ok || !mounted) return;
    setState(() => _revoking = true);
    try {
      await widget.service.revokeShare(widget.alertId);
      if (!mounted) return;
      setState(() {
        _revoking = false;
        _revoked = true;
      });
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() => _revoking = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(alertErrorMessage(e, action: 'turn off the link'))),
      );
    }
  }

  Future<void> _call() async {
    final bool ok = await widget.dialer.dial();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Could not open the phone app. Dial your local '
            'emergency number yourself.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final AlertDetail? d = _detail;
    final List<RecipientDeliveries> people =
        d?.recipients ?? const <RecipientDeliveries>[];
    return DsScreen(
      title: widget.pageTitle ?? alertKindLabel(widget.kind),
      actions: widget.footer,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
          child: Semantics(
            header: true,
            child: Row(
              children: <Widget>[
                Icon(OrbIcons.checkCircle, size: 32, color: c.accentInk),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Text(
                    widget.title ?? '${alertKindLabel(widget.kind)} sent',
                    style: AppType.pageTitle.copyWith(height: AppType.normalLine, color: c.text),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SafetyNotice(
          key: ValueKey<String>('alert-honesty-banner'),
          text: '**$kFamilyNotifiedLine**',
          boldSize: 15,
        ),
        EmergencyCallButton(dialer: widget.dialer, onPressed: _call),
        SectionLine(
          'Who has it',
          trailing: d?.summaryLine,
          trailingKey: const ValueKey<String>('delivery-summary'),
          live: true,
        ),
        if (_loading)
          const DsSkeletonList(rows: 2, avatar: false)
        else ...<Widget>[
          if (_error != null)
            DsNotice(
              tone: DsNoticeTone.danger,
              icon: OrbIcons.warning,
              live: true,
              message: _error!,
              messageSize: 14,
              actions: <Widget>[
                DsPillButton.secondary(
                  label: 'Retry',
                  height: 48,
                  icon: OrbIcons.refresh,
                  onPressed: _retry,
                ),
              ],
            ),
          if (d != null) ...<Widget>[
            if (people.isEmpty)
              const BodyText.note(
                'No delivery details yet. Nobody else in your circle may '
                'have the app set up for notifications.',
              )
            else
              BlockCard(
                children: <Widget>[
                  for (final RecipientDeliveries p in people)
                    RecipientCard(person: p),
                ],
              ),
            if (people.any((RecipientDeliveries p) => p.anyFailed))
              const SafetyNotice(
                tone: DsNoticeTone.danger,
                text: '**Some messages did not go through.** Call or message '
                    'those people directly, or call emergency services if you '
                    'need help now.',
              ),
            if (!d.isSettled && _polls >= _maxPolls)
              DsPillButton.secondary(
                label: 'Refresh status',
                icon: OrbIcons.refresh,
                onPressed: _retry,
              ),
            if (d.hasSms && d.summary.isActive) _linkCard(c),
          ],
        ],
      ],
    );
  }

  /// The link in the texts to the emergency contacts, and the switch-off.
  Widget _linkCard(DsColors c) => DsCard(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.lg,
          vertical: AppSpace.s14,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Location link in the texts',
              style: AppType.body.copyWith(height: AppType.normalLine, color: c.text),
            ),
            const SizedBox(height: AppSpace.xxs),
            Text(
              _revoked
                  ? 'Your emergency contacts can no longer see your position through it.'
                  : 'Your emergency contacts can see your last known position through it.',
              style: AppType.helper.copyWith(height: 1.5, color: c.muted),
            ),
            const SizedBox(height: AppSpace.md),
            if (_revoked)
              Semantics(
                liveRegion: true,
                child: Row(
                  children: <Widget>[
                    Icon(OrbIcons.linkOff, size: 20, color: c.muted),
                    const SizedBox(width: AppSpace.s10),
                    const Expanded(child: BodyText('Location link turned off.')),
                  ],
                ),
              )
            else
              DsPillButton.secondary(
                label: 'Turn off location link',
                // 10 dp from the words, 4 more than a button of this height has.
                iconWidget: const Padding(
                  padding: EdgeInsets.only(right: AppSpace.xs),
                  child: Icon(OrbIcons.linkOff, size: 20),
                ),
                height: 44,
                radius: AppRadius.button,
                fontSize: 14,
                onPressed: _revoking ? null : _revoke,
              ),
          ],
        ),
      );
}

/// The regional emergency dial button. Opens the phone app's dialler with
/// the local emergency number; it never places the call by itself.
class EmergencyCallButton extends StatelessWidget {
  const EmergencyCallButton({
    super.key,
    required this.dialer,
    required this.onPressed,
    this.soft = false,
  });
  final EmergencyDialer dialer;
  final VoidCallback onPressed;

  /// The dark red version, where a solid red SOS button is on the same page.
  final bool soft;

  @override
  Widget build(BuildContext context) {
    if (!dialer.available) {
      return const BodyText(
        'If you are in danger, call your local emergency number now.',
      );
    }
    return KeyedSubtree(
      key: const ValueKey<String>('call-emergency-button'),
      child: soft
          ? SoftDangerButton(label: 'Call emergency services', onPressed: onPressed)
          : DsPillButton(
              label: 'Call emergency services',
              icon: OrbIcons.callW20,
              style: DsPillStyle.danger,
              height: 56,
              onPressed: onPressed,
            ),
    );
  }
}

/// One recipient with a line per channel; each line has an icon, a text label
/// and (for failures) the reason. A block of a [BlockCard].
class RecipientCard extends StatelessWidget {
  const RecipientCard({super.key, required this.person});
  final RecipientDeliveries person;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (person.isContact)
          DsIconTile(OrbIcons.person, size: 40, color: c.muted)
        else
          DsAvatar(name: person.name, id: person.rows.first.recipientUserId, size: 40),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text.rich(
                TextSpan(
                  text: person.name,
                  children: <InlineSpan>[
                    if (person.isContact)
                      TextSpan(
                        text: ' \u00B7 emergency contact',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: c.muted),
                      ),
                  ],
                ),
                style: AppType.body.copyWith(height: AppType.normalLine, color: c.text),
              ),
              for (final AlertDelivery row in person.rows) _DeliveryRow(row: row),
              const SizedBox(height: 1),
            ],
          ),
        ),
      ],
    );
  }
}

class _DeliveryRow extends StatelessWidget {
  const _DeliveryRow({required this.row});
  final AlertDelivery row;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final style = deliveryStateStyle(context, row.state);
    final String channel = deliveryChannelLabel(row.channel);
    final String state = deliveryStateLabel(row.state);
    final bool failed = row.state == DeliveryState.failed;
    return Semantics(
      container: true,
      label: '$channel: $state'
          '${failed ? '. ${deliveryErrorLabel(row.error)}' : ''}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(style.icon, size: 18, color: style.color),
            const SizedBox(width: AppSpace.s10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('$channel: $state', style: AppType.secondary.copyWith(color: c.textSecondary)),
                  if (failed)
                    Text(
                      deliveryErrorLabel(row.error),
                      style: AppType.helper.copyWith(height: 1.4, color: c.dangerLink),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
