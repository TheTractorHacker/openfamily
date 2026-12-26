import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../models/member.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../services/circle_selection.dart';
import '../services/circle_service.dart';
import '../services/location_sharing_service.dart';
import '../services/push_service.dart';
import '../theme/app_theme.dart';
import '../widgets/attention_center.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import 'chat_screen.dart';
import 'circle_detail_screen.dart';
import 'circles_screen.dart';
import 'invite_screen.dart';
import 'notification_settings_screen.dart';
import 'places_screen.dart';
import 'profile_screen.dart';
import 'security_screen.dart';
import 'settings_screen.dart';
import 'welcome_screen.dart';

/// The Circle tab: the circle in use with its people, chat, places, and your own settings.
class CircleTabScreen extends StatefulWidget {
  const CircleTabScreen({
    super.key,
    required this.members,
    required this.userId,
    this.circleId,
    this.service,
  });

  final ValueListenable<List<Member>> members;
  final ValueListenable<String?> userId;

  /// The circle selected on the map (null, or `all`, when none is singled out).
  final ValueListenable<String?>? circleId;

  /// Defaults to [CircleService.instance].
  final CircleService? service;

  @override
  State<CircleTabScreen> createState() => _CircleTabScreenState();
}

class _CircleTabScreenState extends State<CircleTabScreen> {
  List<Circle>? _circles;
  bool _failed = false;
  bool _loggingOut = false;

  /// Members of [_peopleOf]; the avatars of the card.
  List<CircleMember> _people = const <CircleMember>[];
  String? _peopleOf;

  CircleService get _service => widget.service ?? CircleService.instance;

  @override
  void initState() {
    super.initState();
    widget.circleId?.addListener(_onSelection);
    unawaited(LocationSharingService.load());
    unawaited(PushService.load());
    unawaited(_load());
  }

  @override
  void didUpdateWidget(CircleTabScreen old) {
    super.didUpdateWidget(old);
    if (old.circleId == widget.circleId) return;
    old.circleId?.removeListener(_onSelection);
    widget.circleId?.addListener(_onSelection);
  }

  @override
  void dispose() {
    widget.circleId?.removeListener(_onSelection);
    super.dispose();
  }

  void _onSelection() => unawaited(_load());

  /// The one circle chosen on the map, or null when it shows all of them (or has not said yet).
  String? get _chosen {
    final String? id = widget.circleId?.value;
    return id == null || id.isEmpty || id == kAllCircles ? null : id;
  }

  /// The circle this page is about: the one on the map, or the primary (then first) circle when
  /// the map shows all of them. Null while the chosen circle is not in the list, never another
  /// circle in its place: an invite, a chat or a sharing row would then be about the wrong people.
  Circle? get _circle => _target(_circles ?? const <Circle>[]);

  Circle? _target(List<Circle> all) {
    if (all.isEmpty) return null;
    final String? wanted = _chosen;
    if (wanted == null) return all.firstWhere((Circle c) => c.isPrimary, orElse: () => all.first);
    for (final Circle c in all) {
      if (c.id == wanted) return c;
    }
    return null;
  }

  Future<void> _load() async {
    try {
      final List<Circle> all = await _service.listCircles();
      if (!mounted) return;
      setState(() {
        _circles = all;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    final Circle? c = _circle;
    if (c == null) return;
    try {
      final List<CircleMember> people = await _service.listMembers(c.id);
      if (!mounted || _circle?.id != c.id) return;
      setState(() {
        _people = people;
        _peopleOf = c.id;
      });
    } catch (_) {
      // The card still has the name and the count.
    }
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) unawaited(_load());
  }

  Future<void> _openChat() async {
    final NavigatorState nav = Navigator.of(context);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      final List<Circle> all = await _service.listCircles();
      final Circle? target = _target(all);
      if (target == null) {
        messenger.showSnackBar(SnackBar(
          content: Text(all.isEmpty ? 'Join or create a circle to chat.' : 'Could not find this circle. Choose it again with Switch.'),
        ));
        return;
      }
      await nav.push(MaterialPageRoute<void>(
        builder: (_) => ChatScreen(circleId: target.id, circleName: target.name, isAdmin: target.isAdmin),
      ));
      await ChatEvents.refreshUnread();
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not open chat. Try again.')));
    }
  }

  void _invite() {
    final Circle? c = _circle;
    // The invite endpoint without a circle belongs to the primary one; any other circle must
    // be named, or the code would let people into the wrong circle. That includes a chosen circle
    // whose details are not here (still loading, failed, or a list that lacks it).
    final String? id = c == null ? _chosen : (c.isPrimary ? null : c.id);
    unawaited(_push(InviteScreen(circleName: c?.name, circleId: id)));
  }

  /// Chooses the circle the app shows. With one circle there is nothing to choose, so it opens
  /// the page to create, join and manage circles.
  Future<void> _switch() async {
    final List<Circle> all = _circles ?? const <Circle>[];
    if (all.length < 2) return _push(const CirclesScreen());
    final Circle? now = _circle;
    final bool showsAll = widget.circleId?.value == kAllCircles;
    final String? choice = await showDsSheet<String>(
      context,
      builder: (BuildContext ctx) {
        final Widget check = Icon(OrbIcons.checkW22, size: 20, color: DsColors.of(ctx).accentInk);
        return DsSheet(
          title: 'Your circles',
          children: <Widget>[
            const CircleNote('Choose who the map shows.'),
            DsRowGroup(
              nested: true,
              metrics: DsRowMetrics.roomy,
              children: <Widget>[
                DsListRow(
                  leading: circleTile(ctx, OrbIcons.globe, tone: showsAll ? DsTileTone.accent : DsTileTone.neutral),
                  title: 'All circles',
                  subtitle: 'Everyone from every circle',
                  selected: showsAll,
                  wash: false,
                  trailing: showsAll ? check : null,
                  onTap: () => Navigator.of(ctx).pop(kAllCircles),
                ),
                for (final Circle c in all)
                  DsListRow(
                    leading: CircleTile(circle: c, size: 36, accent: !showsAll && c.id == now?.id),
                    title: c.name,
                    subtitle: dsMeta(<String?>[
                      circlePeople(c.memberCount),
                      if (c.isAdmin) 'Admin',
                      if (!c.sharingEnabled) 'Sharing paused',
                      if (!showsAll && c.id == now?.id) 'On the map now',
                    ]),
                    selected: !showsAll && c.id == now?.id,
                    wash: false,
                    trailing: !showsAll && c.id == now?.id ? check : null,
                    onTap: () => Navigator.of(ctx).pop(c.id),
                  ),
              ],
            ),
            DsRowGroup(
              nested: true,
              metrics: DsRowMetrics.roomy,
              children: <Widget>[
                if (now != null)
                  DsListRow(
                    leading: circleTile(ctx, OrbIcons.gear),
                    title: 'Details for ${now.name}',
                    chevron: true,
                    onTap: () => Navigator.of(ctx).pop('details'),
                  ),
                DsListRow(
                  leading: circleTile(ctx, OrbIcons.plus),
                  title: 'Create or join a circle',
                  chevron: true,
                  onTap: () => Navigator.of(ctx).pop('manage'),
                ),
              ],
            ),
          ],
        );
      },
    );
    if (choice == null || !mounted) return;
    if (choice == 'manage') {
      await _push(const CirclesScreen());
    } else if (choice == 'details') {
      await _push(CircleDetailScreen(circle: now!, service: widget.service));
    } else {
      CircleSelection.requested.value = choice;
    }
  }

  /// The phone's own sharing switch, and the way to the switch of one circle.
  Future<void> _locationSharing() async {
    final Circle? c = _circle;
    final bool? details = await showDsSheet<bool>(
      context,
      builder: (BuildContext ctx) => DsSheet(
        title: 'Location sharing',
        children: <Widget>[
          const CircleNote('When off, this phone stops reporting your position to all of your circles.'),
          DsRowGroup(
            nested: true,
            metrics: DsRowMetrics.roomy,
            children: <Widget>[
              ValueListenableBuilder<bool>(
                valueListenable: LocationSharingService.enabled,
                builder: (BuildContext ctx, bool on, _) => DsToggleRow(
                  leading: circleTile(ctx, on ? OrbIcons.pin : OrbIcons.pinOff, tone: on ? DsTileTone.accent : DsTileTone.neutral),
                  title: 'Location sharing',
                  subtitle: on ? 'On: your circles see you' : 'Off: you are hidden',
                  value: on,
                  onChanged: (bool v) => unawaited(LocationSharingService.setEnabled(v)),
                ),
              ),
              if (c != null)
                DsListRow(
                  leading: circleTile(ctx, OrbIcons.people),
                  title: 'Sharing with ${c.name}',
                  subtitle: c.sharingEnabled ? 'Sharing' : 'Paused',
                  chevron: true,
                  onTap: () => Navigator.of(ctx).pop(true),
                ),
            ],
          ),
        ],
      ),
    );
    if (details == true && c != null && mounted) await _push(CircleDetailScreen(circle: c, service: widget.service));
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    final bool sure = await showDsConfirm(
      context,
      title: 'Log out?',
      message: 'You will need to sign in again on this device.',
      confirmLabel: 'Log out',
    );
    if (!sure || !mounted) return;
    setState(() => _loggingOut = true);
    try {
      await AuthService.logout();
    } catch (_) {
      if (!mounted) return;
      setState(() => _loggingOut = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not log out safely. Please try again.')),
      );
      return;
    }
    if (!mounted) return;
    // Clear the stack so the back button can't return to the (now logged-out) map.
    unawaited(Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const WelcomeScreen()),
      (_) => false,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsScreen(
      title: 'Circle',
      root: true,
      onRefresh: _load,
      header: Row(
        children: <Widget>[
          Expanded(
            child: Semantics(
              header: true,
              child: Text('Circle', style: AppType.rootTitle.copyWith(color: c.text)),
            ),
          ),
          const AttentionButton(),
        ],
      ),
      children: <Widget>[
        ValueListenableBuilder<List<Member>>(
          valueListenable: widget.members,
          builder: (BuildContext context, List<Member> roster, _) => _card(roster),
        ),
        _tiles(),
        const DsGap(20),
        const DsSectionHeader('You', padding: EdgeInsets.zero),
        _you(),
        DsButton(
          label: 'Log out on this phone',
          style: DsPillStyle.dangerOutline,
          height: 48,
          fontSize: 14,
          onPressed: _loggingOut ? null : _logout,
        ),
      ],
    );
  }

  Widget _card(List<Member> roster) {
    final DsColors c = DsColors.of(context);
    final Circle? circle = _circle;
    final bool none = _circles?.isEmpty ?? false;
    final String? me = widget.userId.value;
    // The people of the circle itself; until they are known, whoever the map has.
    final List<(String, String)> people = circle != null && _peopleOf == circle.id
        ? <(String, String)>[for (final CircleMember m in _people) (m.userId, m.name)]
        : none
            ? const <(String, String)>[]
            : <(String, String)>[for (final Member m in roster) (m.id, m.name)];
    final int count = circle?.memberCount ?? people.length;
    final int shown = people.length > 5 ? 4 : people.length;
    return DsCard(
      radius: AppRadius.card,
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        circle?.name ?? (none ? 'No circle yet' : 'Your circle'),
                        style: AppType.heading.copyWith(height: 22 / 18, color: c.text),
                      ),
                      Text(
                        none
                            ? 'Create one, or join with a code'
                            : circle == null && _failed
                                ? 'Could not load your circles. Pull down to try again.'
                                : dsMeta(<String?>[
                                    if (count > 0) circlePeople(count),
                                    if (circle?.isAdmin ?? false) 'you manage this circle',
                                  ]),
                        style: AppType.helper.copyWith(height: 14 / 12, color: c.muted),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.md),
              DsButton.small(
                padding: 13,
                label: none ? 'Add' : 'Switch',
                semanticLabel: none ? 'Create or join a circle' : 'Switch circle',
                height: 36,
                onPressed: _switch,
              ),
            ],
          ),
          if (!none) ...<Widget>[
            const SizedBox(height: AppSpace.s14),
            Row(
              children: <Widget>[
                Expanded(
                  child: Semantics(
                    label: people.map(((String, String) p) => p.$2).join(', '),
                    excludeSemantics: true,
                    child: Wrap(
                      spacing: AppSpace.sm,
                      runSpacing: AppSpace.sm,
                      children: <Widget>[
                        for (final (String, String) p in people.take(shown))
                          CirclePersonAvatar(id: p.$1, name: p.$2, you: p.$1 == me, size: 40, fontSize: 16, roster: roster),
                        if (people.length > shown)
                          DsAvatar(
                            name: '',
                            color: c.raised,
                            size: 40,
                            child: Center(
                              child: Text(
                                '+${people.length - shown}',
                                textScaler: TextScaler.noScaling,
                                style: AppType.label.copyWith(color: c.textSecondary),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                DsButton(
                  label: 'Invite',
                  semanticLabel: 'Invite people',
                  height: 40,
                  radius: AppRadius.pill,
                  padding: AppSpace.lg,
                  onPressed: _invite,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _tiles() => IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: ValueListenableBuilder<int>(
                valueListenable: ChatEvents.unreadTotal,
                builder: (BuildContext context, int n, _) => _Tile(
                  icon: OrbIcons.chat,
                  label: 'Chat',
                  semanticLabel: n == 0 ? 'Chat' : 'Chat, $n unread',
                  badge: n == 0 ? null : (n > 99 ? '99+' : '$n'),
                  onTap: _openChat,
                ),
              ),
            ),
            const SizedBox(width: AppSpace.s10),
            Expanded(
              child: _Tile(
                icon: OrbIcons.pin,
                label: 'Places',
                semanticLabel: 'Places',
                onTap: () => _push(const PlacesScreen()),
              ),
            ),
          ],
        ),
      );

  Widget _you() {
    final DsColors c = DsColors.of(context);
    return DsRowGroup(
      metrics: DsRowMetrics.plain,
      children: <Widget>[
        ValueListenableBuilder<String?>(
          valueListenable: widget.userId,
          builder: (BuildContext context, String? me, _) => ValueListenableBuilder<List<Member>>(
            valueListenable: widget.members,
            builder: (BuildContext context, List<Member> all, _) {
              String? name;
              for (final Member m in all) {
                if (m.id == me) name = m.name;
              }
              return DsListRow(
                title: 'Profile',
                plainTitle: true,
                value: name,
                onTap: () => _push(const ProfileScreen()),
              );
            },
          ),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: LocationSharingService.enabled,
          builder: (BuildContext context, bool on, _) {
            final Circle? circle = _circle;
            final bool paused = circle != null && !circle.sharingEnabled;
            return DsListRow(
              title: 'Location sharing',
              plainTitle: true,
              value: !on ? 'Off' : (paused ? 'Paused in this circle' : 'On'),
              valueColor: on && !paused ? c.accentInk : null,
              onTap: _locationSharing,
            );
          },
        ),
        ValueListenableBuilder<bool>(
          valueListenable: PushService.enabled,
          builder: (BuildContext context, bool on, _) => DsListRow(
            title: 'Notifications',
            plainTitle: true,
            value: on ? 'On' : 'Off',
            onTap: () => _push(const NotificationSettingsScreen()),
          ),
        ),
        DsListRow(
          title: 'Security',
          plainTitle: true,
          value: 'Password, devices',
          onTap: () => _push(const SecurityScreen()),
        ),
        DsListRow(
          title: 'All settings',
          plainTitle: true,
          chevron: true,
          onTap: () => _push(const SettingsScreen()),
        ),
      ],
    );
  }
}

/// Chat and Places: a 64 dp card with an accent icon.
class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.semanticLabel, required this.onTap, this.badge});

  final IconData icon;
  final String label;
  final String semanticLabel;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 62),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 22, color: c.accentInk),
            const SizedBox(width: AppSpace.s10),
            Flexible(
              child: Text(label, style: AppType.text.copyWith(fontWeight: FontWeight.w600, color: c.text)),
            ),
            if (badge != null) ...<Widget>[
              const SizedBox(width: AppSpace.sm),
              Badge(key: const Key('chat-unread-badge'), label: Text(badge!)),
            ],
          ],
        ),
      ),
    );
  }
}
