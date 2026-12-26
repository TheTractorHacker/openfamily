import '../services/attention_service.dart';
import '../services/chat_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/member.dart';
import '../services/driving/crash_watcher.dart';
import '../services/perf/perf_monitor.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/tab_bar.dart';
import '../widgets/location_tab_view.dart';
import 'circle_tab_screen.dart';
import 'driving_tab_screen.dart';
import 'map_screen.dart';
import 'onboarding_screen.dart';
import 'safety_hub_screen.dart';

/// The four top-level destinations.
enum AppTab { location, driving, safety, circle }

/// The main app scaffold: a bottom [DsTabBar] over four tabs.
///
/// * Tabs are built lazily on first visit and then kept alive (the map keeps
///   its camera, WebSocket and reporter while you look at another tab).
/// * Back from any other tab returns to the Map first; back on the Map
///   leaves the app as before.
/// * Anything that needs to switch tabs (a push notification route, the alert
///   router) calls [AppShell.requestTab]; screens pushed on the root
///   navigator (alert received, SOS...) simply cover the bar.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.initialTab = AppTab.location,
    this.tabBuilders,
  });

  final AppTab initialTab;

  /// Replaces tab bodies; used by tests to avoid the live map.
  final Map<AppTab, WidgetBuilder>? tabBuilders;

  /// Deep-link hook: set to switch the visible shell tab. The shell resets it
  /// to null once handled. Safe to set before the shell exists; it is picked
  /// up on mount.
  static final ValueNotifier<AppTab?> requestedTab = ValueNotifier<AppTab?>(
    null,
  );

  static void requestTab(AppTab tab) => requestedTab.value = tab;

  /// Wide screens (tablet, foldable, any landscape) get a [NavigationRail]
  /// on the leading edge instead of the bottom bar, which would eat scarce
  /// landscape height.
  static bool useRail(Size size) =>
      size.width >= 840 || (size.width > size.height && size.width >= 560);

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late AppTab _tab = widget.initialTab;
  late final Set<AppTab> _visited = <AppTab>{widget.initialTab};

  /// One roster shared by every tab, fed by the Location tab's subscription.
  final ValueNotifier<List<Member>> _members = ValueNotifier<List<Member>>(
    const <Member>[],
  );
  final ValueNotifier<String?> _userId = ValueNotifier<String?>(null);

  /// The circle selected on the map pill, shared with the Driving tab.
  final ValueNotifier<String?> _circleId = ValueNotifier<String?>(null);

  /// A person's full view on the map tab has the whole screen: no tab bar under it (its back
  /// button, or the system one, brings everyone and the bar back).
  final ValueNotifier<bool> _personOpen = ValueNotifier<bool>(false);
  void _onPersonOpen() => setState(() {});

  late final CrashWatcher _crashWatcher = CrashWatcher(() => context);

  @override
  void initState() {
    super.initState();
    _crashWatcher.start();
    // The real app (tests pass tabBuilders) wires the attention center's network-backed sources.
    if (widget.tabBuilders == null) AttentionService.instance.start();
    AppShell.requestedTab.addListener(_onRequested);
    _userId.addListener(_onUser);
    _personOpen.addListener(_onPersonOpen);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onRequested());
  }

  @override
  void dispose() {
    AppShell.requestedTab.removeListener(_onRequested);
    _crashWatcher.stop();
    _members.dispose();
    _userId.removeListener(_onUser);
    _userId.dispose();
    _circleId.dispose();
    _personOpen
      ..removeListener(_onPersonOpen)
      ..dispose();
    super.dispose();
  }

  /// First-run walkthrough: once the signed-in user's id is known, show it
  /// if this user has not seen it on this device.
  void _onUser() {
    final String? id = _userId.value;
    if (id == null || id.isEmpty || !mounted) return;
    OnboardingScreen.maybeShow(context, id);
  }

  void _onRequested() {
    final AppTab? t = AppShell.requestedTab.value;
    if (t == null || !mounted) return;
    AppShell.requestedTab.value = null;
    _select(t);
  }

  void _select(AppTab t) {
    if (t == _tab) return;
    HapticFeedback.selectionClick();
    PerfMonitor.instance.setShellTab(t.name);
    setState(() {
      _tab = t;
      _visited.add(t);
    });
  }

  /// Tab bodies, created once on first visit. Handing the framework the SAME
  /// widget instance on every shell rebuild (each tab switch is a setState)
  /// means switching tabs no longer rebuilds all visited tabs, map included.
  final Map<AppTab, Widget> _bodies = <AppTab, Widget>{};

  /// The tabs. It is moved (not rebuilt) between the phone layout
  /// and the rail layout, so folding or unfolding the phone, rotating it or
  /// resizing a multi-window pane never recreates the map, its camera, the
  /// live connection or any tab's state.
  final GlobalKey _stackKey = GlobalKey(debugLabel: 'shell-stack');

  @override
  void didUpdateWidget(AppShell old) {
    super.didUpdateWidget(old);
    if (!identical(old.tabBuilders, widget.tabBuilders)) _bodies.clear();
  }

  Widget _body(AppTab t) {
    if (!_visited.contains(t)) return const SizedBox.shrink();
    return _bodies[t] ??= _createBody(t);
  }

  Widget _createBody(AppTab t) {
    final WidgetBuilder? override = widget.tabBuilders?[t];
    if (override != null) return Builder(builder: override);
    switch (t) {
      case AppTab.location:
        return MapScreen(
          membersSink: _members,
          userIdSink: _userId,
          circleIdSink: _circleId,
          personOpenSink: _personOpen,
        );
      case AppTab.driving:
        return DrivingTabScreen(
          members: _members,
          userId: _userId,
          circleId: _circleId,
        );
      case AppTab.safety:
        return const SafetyHubScreen();
      case AppTab.circle:
        return CircleTabScreen(
          members: _members,
          userId: _userId,
          circleId: _circleId,
        );
    }
  }

  /// The Circle tab carries the unread family-chat count.
  static final List<DsTab> _items = <DsTab>[
    const DsTab(icon: OrbIcons.pin, label: 'Map'),
    const DsTab(icon: OrbIcons.car, label: 'Driving'),
    const DsTab(icon: OrbIcons.shield, label: 'Safety'),
    DsTab(icon: OrbIcons.people, label: 'Circle', badge: ChatEvents.unreadTotal),
  ];

  @override
  Widget build(BuildContext context) {
    final Size window = MediaQuery.sizeOf(context);
    final bool rail = AppShell.useRail(window);
    // Beside the map (tablet) the person view is a panel, and the bar stays.
    final bool fullMap = _personOpen.value && _tab == AppTab.location && !LocationTabView.isTwoPaneSize(window);
    final Widget tabs = IndexedStack(
      index: _tab.index,
      children: <Widget>[
        for (final AppTab t in AppTab.values)
          // Hidden tabs must not take focus or announce to screen readers.
          ExcludeSemantics(
            excluding: t != _tab,
            child: TickerMode(enabled: t == _tab, child: _body(t)),
          ),
      ],
    );
    // No banner sits above the tabs any more: whatever needs the person's
    // attention is an item behind the small icon in each tab's top bar
    // (widgets/attention_center.dart), so nothing pushes a screen down and
    // every tab keeps its own status-bar inset.
    final Widget stack = KeyedSubtree(key: _stackKey, child: tabs);
    return PopScope(
      canPop: _tab == AppTab.location,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) _select(AppTab.location);
      },
      child: Scaffold(
        body: rail
            ? Row(
                children: <Widget>[
                  // The rail keeps clear of the cutout and system bars; the
                  // body then no longer needs the leading inset.
                  ColoredBox(
                    color: DsColors.of(context).nav,
                    child: SafeArea(
                    right: false,
                    child: NavigationRail(
                      selectedIndex: _tab.index,
                      onDestinationSelected: (int i) =>
                          _select(AppTab.values[i]),
                      labelType: NavigationRailLabelType.all,
                      destinations: <NavigationRailDestination>[
                        for (final DsTab t in _items)
                          NavigationRailDestination(
                            icon: t.iconWidget(context),
                            label: Text(t.label),
                          ),
                      ],
                    ),
                  ),
                  ),
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeLeft: true,
                      child: stack,
                    ),
                  ),
                ],
              )
            : stack,
        bottomNavigationBar: rail || fullMap
            ? null
            : DsTabBar(
                tabs: _items,
                selectedIndex: _tab.index,
                onSelected: (int i) => _select(AppTab.values[i]),
              ),
      ),
    );
  }
}
