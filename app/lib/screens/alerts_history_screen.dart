import 'package:flutter/material.dart';

import '../models/alert.dart';
import '../services/alert_service.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/member_status.dart' show formatClock;
import '../utils/self_label.dart';
import '../widgets/ds/ds.dart';
import '../widgets/safety_kit.dart';
import 'alert_received_screen.dart';
import 'alert_status_screen.dart';

/// Family alert history (newest first): who, when, what type, and for your
/// own alerts a delivery summary on the detail screen.
class AlertsHistoryScreen extends StatefulWidget {
  const AlertsHistoryScreen({
    super.key,
    this.service = const AlertService(),
    this.selfUserId,
    this.pageSize = 20,
  });

  final AlertService service;

  /// Defaults to the id learned from the WebSocket welcome frame.
  final String? selfUserId;
  final int pageSize;

  @override
  State<AlertsHistoryScreen> createState() => _AlertsHistoryScreenState();
}

class _AlertsHistoryScreenState extends State<AlertsHistoryScreen> {
  final List<AlertSummary> _items = <AlertSummary>[];
  String? _next;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String? _moreError;

  String? get _self => widget.selfUserId ?? AlertEvents.selfUserId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final AlertPage p = await widget.service.list(limit: widget.pageSize);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(p.alerts);
        _next = p.nextBefore;
        _loading = false;
      });
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = alertErrorMessage(e, action: 'load alerts');
      });
    }
  }

  Future<void> _more() async {
    final String? before = _next;
    if (before == null || _loadingMore) return;
    setState(() {
      _loadingMore = true;
      _moreError = null;
    });
    try {
      final AlertPage p =
          await widget.service.list(limit: widget.pageSize, before: before);
      if (!mounted) return;
      setState(() {
        _items.addAll(p.alerts);
        _next = p.nextBefore;
        _loadingMore = false;
      });
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _moreError = alertErrorMessage(e, action: 'load more');
      });
    }
  }

  void _open(AlertSummary a) {
    if (a.kind.isBubble) return; // history only; there is no delivery to show
    final bool mine = _self != null && a.userId == _self;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => mine
          ? AlertStatusScreen(
              alertId: a.id, kind: a.kind, service: widget.service)
          : AlertReceivedScreen(alert: a, service: widget.service),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final bool list = !_loading && _error == null && _items.isNotEmpty;
    if (!list) return DsScreen(title: 'Alert history', body: _emptyBody());
    // One card per day, newest day first.
    final List<List<AlertSummary>> days = <List<AlertSummary>>[];
    for (final AlertSummary a in _items) {
      if (days.isEmpty || dayLabel(days.last.first.createdAt) != dayLabel(a.createdAt)) {
        days.add(<AlertSummary>[]);
      }
      days.last.add(a);
    }
    return DsScreen(
      title: 'Alert history',
      onRefresh: _load,
      notice: _moreError == null ? null : ErrorNotice(_moreError!),
      actions: <Widget>[
        if (_next != null)
          _loadingMore
              ? const Center(child: CircularProgressIndicator())
              : DsPillButton.secondary(label: 'Load older alerts', onPressed: _more),
      ],
      children: <Widget>[
        for (final List<AlertSummary> day in days) ...<Widget>[
          SectionLine(dayLabel(day.first.createdAt)),
          DsRowGroup(
            metrics: DsRowMetrics.event,
            children: <Widget>[
              for (final AlertSummary a in day)
                AlertTile(
                  alert: a,
                  isMine: _self != null && a.userId == _self,
                  onTap: () => _open(a),
                ),
            ],
          ),
        ],
        const BodyText.note('Open one of your own alerts to see who received it.'),
      ],
    );
  }

  Widget _emptyBody() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(AppSpace.lg),
        child: DsSkeletonList(rows: 5),
      );
    }
    if (_error != null) {
      return DsErrorState(
        icon: OrbIcons.cloudOff,
        title: 'Could not load alerts',
        message: _error!,
        onRetry: _load,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const <Widget>[
          SizedBox(height: AppSpace.xxxl),
          DsEmptyState(
            icon: OrbIcons.bell,
            title: 'No alerts yet',
            message: 'Check-ins, help requests and SOS from your circle '
                'will be listed here.',
          ),
        ],
      ),
    );
  }
}

/// One alert of the history: the kind as icon and words, when, and whether it is still active.
class AlertTile extends StatelessWidget {
  const AlertTile({
    super.key,
    required this.alert,
    required this.isMine,
    required this.onTap,
  });

  final AlertSummary alert;
  final bool isMine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Widget tile = switch (alert.kind) {
      AlertKind.sos => const DsIconTile(OrbIcons.warning, size: 40, tone: DsTileTone.danger),
      AlertKind.help => DsIconTile(OrbIcons.megaphone, size: 40, color: c.warningAccent),
      AlertKind.checkIn => DsIconTile(OrbIcons.pin, size: 40, color: c.accentInk),
      AlertKind.bubbleCreated ||
      AlertKind.bubbleEntered ||
      AlertKind.bubbleLeft =>
        DsIconTile(OrbIcons.bubblesSmall, size: 40, color: c.muted),
      AlertKind.unknown => DsIconTile(OrbIcons.bell, size: 40, color: c.muted),
    };
    final String who = isMine ? selfLabel(alert.senderName) : alert.senderName;
    final String status = alert.isActive ? 'Active' : 'Resolved';
    final bool bubble = alert.kind.isBubble;
    // The day is in the section label above, so the row only adds the time.
    final bool recent = DateTime.now().difference(alert.createdAt).inMinutes < 60;
    final String when = recent ? formatAlertTime(alert.createdAt) : formatClock(alert.createdAt);
    final String line = dsMeta(<String>[alertKindLabel(alert.kind), if (bubble) alert.note, when]);
    return Semantics(
      button: !bubble,
      label: '$who, ${dayLabel(alert.createdAt)}, $line${bubble ? '' : ', $status'}',
      excludeSemantics: true,
      onTap: bubble ? null : onTap,
      child: DsListRow(
        title: who,
        subtitle: line,
        leading: tile,
        trailing: bubble
            ? null
            : alert.isActive
                ? ToneChip(status, tone: DsNoticeTone.warning)
                : Text(status, style: AppType.helper.copyWith(color: c.muted)),
        chevron: !bubble,
        onTap: bubble ? null : onTap,
      ),
    );
  }
}
