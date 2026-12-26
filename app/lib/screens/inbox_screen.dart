import 'package:flutter/material.dart';

import '../models/inbox.dart';
import '../services/inbox_service.dart';
import '../theme/app_theme.dart';
import '../utils/member_status.dart' show formatClock;
import '../widgets/ds/ds.dart';
import '../widgets/safety_kit.dart';
import 'app_shell.dart';
import '../services/error_copy.dart';

/// "Activity": check-ins other people sent you and live shares they started
/// with you. Tapping a row focuses that person on the map.
class InboxScreen extends StatefulWidget {
  const InboxScreen({
    super.key,
    this.service = const ApiInboxService(),
    this.onOpenMember,
  });

  final InboxService service;

  /// Defaults to switching to the map tab and focusing the member there.
  final void Function(BuildContext context, InboxItem item)? onOpenMember;

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  List<InboxItem> _items = const <InboxItem>[];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    InboxStore.instance.markSeen();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _items.isEmpty;
      _error = null;
    });
    try {
      final List<InboxItem> l = await widget.service.load();
      if (!mounted) return;
      InboxStore.instance.items.value = l;
      InboxStore.instance.markSeen();
      setState(() {
        _items = l;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = actionFailedMessage(e, 'load your inbox');
      });
    }
  }

  void _open(InboxItem item) {
    final void Function(BuildContext, InboxItem)? custom = widget.onOpenMember;
    if (custom != null) {
      custom(context, item);
      return;
    }
    InboxFocus.memberId.value = item.userId;
    AppShell.requestTab(AppTab.location);
    Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return DsScreen(title: 'Activity', body: _emptyBody());
    final List<InboxItem> live = _items.where((InboxItem i) => i.kind == InboxKind.liveShare).toList();
    final List<InboxItem> checkIns = _items.where((InboxItem i) => i.kind != InboxKind.liveShare).toList();
    return DsScreen(
      title: 'Activity',
      onRefresh: _load,
      children: <Widget>[
        const BodyText('Check-ins and live locations sent to you. Tap one to see that person on the map.'),
        if (_error != null) ErrorNotice(_error!),
        if (live.isNotEmpty) ..._section('Sharing live now', live),
        if (checkIns.isNotEmpty) ..._section('Check-ins', checkIns),
      ],
    );
  }

  List<Widget> _section(String title, List<InboxItem> items) => <Widget>[
        SectionLine(title),
        DsRowGroup(
          metrics: DsRowMetrics.event,
          children: <Widget>[
            for (final InboxItem i in items) InboxTile(item: i, onTap: () => _open(i)),
          ],
        ),
      ];

  Widget _emptyBody() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(AppSpace.lg),
        child: DsSkeletonList(rows: 4),
      );
    }
    if (_error != null) {
      return DsErrorState(
        icon: OrbIcons.cloudOff,
        title: 'Could not load activity',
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
            title: 'Nothing yet',
            message: 'Check-ins and live location shares from your circle '
                'will show up here.',
          ),
        ],
      ),
    );
  }
}

class InboxTile extends StatelessWidget {
  const InboxTile({super.key, required this.item, required this.onTap, this.now});

  final InboxItem item;
  final VoidCallback onTap;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final bool share = item.kind == InboxKind.liveShare;
    final String sub = share
        ? (item.paused ? 'Paused' : 'Until ${item.expiresAt == null ? 'they stop' : formatClock(item.expiresAt!)}')
        : dsMeta(<String>[formatAlertTime(item.at, now: now), if (item.hasPin) 'pin on map']);
    return Semantics(
      button: true,
      label: '${item.title}. $sub',
      excludeSemantics: true,
      onTap: onTap,
      child: DsListRow(
        title: item.title,
        subtitle: sub,
        leading: DsAvatar(name: item.name, id: item.userId, size: 40, fontSize: 13.3),
        trailing: item.hasPin && !share
            ? Icon(OrbIcons.pin, size: 18, color: DsColors.of(context).accentInk)
            : null,
        chevron: true,
        onTap: onTap,
      ),
    );
  }
}

/// A slim banner offering the newest unseen check-in / share; shown above the
/// map. Renders nothing when there is nothing new.
class InboxBanner extends StatelessWidget {
  const InboxBanner({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: InboxStore.instance.unseen,
      builder: (BuildContext context, int count, _) {
        final InboxItem? item = InboxStore.instance.newestUnseen;
        if (count == 0 || item == null) return const SizedBox.shrink();
        final DsColors c = DsColors.of(context);
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.sm),
          child: Semantics(
            button: true,
            child: Material(
              color: c.card,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
                side: BorderSide(color: c.borderStrong),
              ),
              child: InkWell(
                key: const ValueKey<String>('inbox-banner'),
                onTap: onOpen,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 46),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.s14, vertical: AppSpace.xs),
                    child: Row(
                      children: <Widget>[
                        Icon(OrbIcons.pin, size: 18, color: c.accentInk),
                        const SizedBox(width: AppSpace.s10),
                        Expanded(
                          child: Text(
                            count > 1 ? '${item.title} (+${count - 1})' : item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.secondary.copyWith(height: AppType.normalLine, color: c.text),
                          ),
                        ),
                        const SizedBox(width: AppSpace.s10),
                        Icon(OrbIcons.chevronRight, size: 16, color: c.faint),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
