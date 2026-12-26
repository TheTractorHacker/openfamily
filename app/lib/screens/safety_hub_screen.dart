import 'package:flutter/material.dart';

import '../models/inbox.dart';
import '../services/api_client.dart';
import '../services/inbox_service.dart';
import '../services/server_features.dart';
import '../utils/member_status.dart' show formatClock;
import '../widgets/attention_center.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/safety_kit.dart';
import 'alerts_history_screen.dart';
import 'check_in_screen.dart';
import 'crash_reports_screen.dart';
import 'help_alert_screen.dart';
import 'inbox_screen.dart';
import 'safety_screen.dart';
import 'sos_screen.dart';

/// The Safety tab: SOS first, then check-in and help, the newest activity, and
/// the records and contacts. Each control opens the existing screen unchanged.
class SafetyHubScreen extends StatefulWidget {
  const SafetyHubScreen({super.key, this.loadCrashes, this.smsConfigured});

  /// Reads `/crashes`; replaced in tests.
  final Future<dynamic> Function()? loadCrashes;

  /// When null, uses [ServerFeatures.smsConfigured].
  final bool? smsConfigured;

  @override
  State<SafetyHubScreen> createState() => _SafetyHubScreenState();
}

class _SafetyHubScreenState extends State<SafetyHubScreen> {
  /// Null until the server answered: then the row must not claim "None so far".
  String? _crashLine;

  bool _shown = false;

  /// Reads the count each time the tab comes into view (the shell keeps hidden tabs alive, with
  /// their tickers off), so an old "None so far" never stays up.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool shown = TickerMode.valuesOf(context).enabled;
    if (shown && !_shown) _countCrashes();
    _shown = shown;
  }

  Future<void> _countCrashes() async {
    try {
      final dynamic r = await (widget.loadCrashes ?? () => ApiClient.get('/crashes'))();
      final Object? list = r is Map ? r['crashes'] : null;
      if (!mounted || list is! List) return;
      final int open = list.where((Object? c) => c is Map && c['status'] != 'ok' && c['status'] != 'false_alarm').length;
      setState(() => _crashLine = list.isEmpty
          ? 'None so far'
          : open > 0
              ? '$open possible crash${open == 1 ? '' : 'es'}'
              : '${list.length} in the last 90 days');
    } catch (_) {
      // The row keeps its general description; the screen behind it explains errors.
    }
  }

  Future<void> _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool sms = widget.smsConfigured ?? ServerFeatures.instance.smsConfigured;
    return DsScreen(
      title: 'Safety',
      root: true,
      // The title keeps its place when the attention button (48 dp) appears next to it.
      header: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Semantics(
              header: true,
              child: Text('Safety', style: AppType.rootTitle.copyWith(color: c.text)),
            ),
          ),
          const AttentionButton(),
        ],
      ),
      children: <Widget>[
        DsPillButton(
          label: 'Send SOS',
          icon: OrbIcons.warningW20,
          iconSize: 22,
          style: DsPillStyle.danger,
          height: 60,
          radius: AppRadius.lg,
          fontSize: 17,
          onPressed: () => _push(const SosScreen()),
          semanticLabel: 'Send an SOS to your circle',
        ),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: _ActionTile(
                  icon: OrbIcons.checkCircle,
                  color: c.accentInk,
                  title: 'Check in',
                  subtitle: 'Send where you are',
                  onTap: () => _push(const CheckInScreen()),
                ),
              ),
              const SizedBox(width: AppSpace.s10),
              Expanded(
                child: _ActionTile(
                  icon: OrbIcons.megaphone,
                  color: c.warningAccent,
                  title: 'Ask for help',
                  subtitle: 'Less urgent than SOS',
                  onTap: () => _push(const HelpAlertScreen()),
                ),
              ),
            ],
          ),
        ),
        const SectionLine('Recent'),
        ValueListenableBuilder<List<InboxItem>>(
          valueListenable: InboxStore.instance.items,
          builder: (BuildContext context, List<InboxItem> items, _) =>
              _RecentCard(item: items.isEmpty ? null : items.first, onAll: () => _push(const InboxScreen())),
        ),
        const DsGap(AppSpace.lg),
        DsRowGroup(
          children: <Widget>[
            _HubRow(
              icon: OrbIcons.contactCard,
              title: 'Emergency contacts',
              subtitle: sms ? 'Texted when you send an SOS' : 'Text alerts are not set up',
              onTap: () => _push(const SafetyScreen()),
            ),
            _HubRow(
              icon: OrbIcons.car,
              title: 'Crash reports',
              subtitle: _crashLine ?? 'Possible crashes in your circle',
              onTap: () => _push(const CrashReportsScreen()),
            ),
            _HubRow(
              icon: OrbIcons.clock,
              title: 'Alert history',
              subtitle: 'Past SOS, help and check-ins',
              onTap: () => _push(const AlertsHistoryScreen()),
            ),
          ],
        ),
      ],
    );
  }
}

/// Title 600 over a 12 dp muted line, both at the font's own line height.
class _TwoLines extends StatelessWidget {
  const _TwoLines(this.title, this.subtitle, {this.size = 15});

  final String title;
  final String subtitle;
  final double size;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title, style: AppType.body.copyWith(fontSize: size, height: AppType.normalLine, color: c.text)),
        Text(subtitle, style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted)),
      ],
    );
  }
}

/// The square-ish "Check in" / "Ask for help" card.
class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DsCard(
        padding: const EdgeInsets.all(AppSpace.s14),
        onTap: onTap,
        child: ConstrainedBox(
          // 104 dp with the padding and the outline.
          constraints: const BoxConstraints(minHeight: 74),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Icon(icon, size: 24, color: color),
              _TwoLines(title, subtitle),
            ],
          ),
        ),
      );
}

/// The newest check-in or live share, and the way to all of them.
class _RecentCard extends StatelessWidget {
  const _RecentCard({required this.item, required this.onAll});

  final InboxItem? item;
  final VoidCallback onAll;

  static (String, String) _words(InboxItem i) {
    if (i.kind == InboxKind.liveShare) {
      return (i.title, i.paused ? 'Paused' : (i.expiresAt == null ? 'Live now' : 'Until ${formatClock(i.expiresAt!)}'));
    }
    final DateTime now = DateTime.now();
    final bool today = i.at.year == now.year && i.at.month == now.month && i.at.day == now.day;
    final String when = today ? formatClock(i.at) : formatAlertTime(i.at, now: now);
    return ('${i.name} checked in', dsMeta(<String>[i.note, when]));
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final InboxItem? i = item;
    final (String title, String line) =
        i == null ? ('Nothing yet', 'Check-ins sent to you show up here') : _words(i);
    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          MergeSemantics(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.s10),
                child: Row(
                  children: <Widget>[
                    if (i == null)
                      const DsAvatar(name: '', icon: OrbIcons.bell)
                    else
                      DsAvatar(name: i.name, id: i.userId, fontSize: 16),
                    const SizedBox(width: AppSpace.md),
                    Expanded(child: _TwoLines(title, line, size: 14)),
                  ],
                ),
              ),
            ),
          ),
          Divider(height: 1, color: c.divider),
          DsPillButton.text(
            label: 'See all activity',
            height: 48,
            fontSize: 13,
            color: c.accentInk,
            onPressed: onAll,
          ),
        ],
      ),
    );
  }
}

/// 64 dp row with a bare 22 dp icon.
class _HubRow extends StatelessWidget {
  const _HubRow({required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 63),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: DsRowScope.maybeOf(context)?.inset ?? 17, vertical: AppSpace.sm),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 22, color: c.muted),
                const SizedBox(width: AppSpace.s14),
                Expanded(child: _TwoLines(title, subtitle)),
                const SizedBox(width: AppSpace.s14),
                Icon(OrbIcons.chevronRight, size: 16, color: c.faint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
