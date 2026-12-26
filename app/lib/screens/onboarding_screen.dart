import 'dart:async';

import 'package:flutter/material.dart';

import '../services/battery_optimization_service.dart';
import '../services/onboarding_service.dart';
import '../services/permission_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'create_circle_screen.dart';
import 'invite_screen.dart';
import 'join_circle_screen.dart';
import 'keep_alive_screen.dart';

/// Short, skippable first-run walkthrough. Shown once per user per device
/// (see [OnboardingService]) and replayable from Settings.
///
/// Every action is an injectable callback so tests never touch platform
/// plugins; the defaults call the app's existing services and screens.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.userId,
    this.requestLocation,
    this.requestNotifications,
    this.openBatterySettings,
    this.openInvite,
    this.openJoin,
    this.openCreate,
    this.persist = true,
  });

  final String userId;

  /// Persist "seen" on Skip/Done. Replays pass true as well; harmless.
  final bool persist;

  final Future<void> Function()? requestLocation;
  final Future<void> Function()? requestNotifications;
  final Future<void> Function()? openBatterySettings;
  final VoidCallback? openInvite;
  final VoidCallback? openJoin;
  final VoidCallback? openCreate;

  /// Pushes the walkthrough as a full-screen route.
  static Future<void> show(BuildContext context, String userId) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => OnboardingScreen(userId: userId),
        ),
      );

  /// Shows the walkthrough if this user has not seen it on this device.
  static Future<void> maybeShow(BuildContext context, String userId) async {
    if (!OnboardingService.claimCheck(userId)) return;
    final bool seen = await OnboardingService.hasSeen(userId);
    if (seen || !context.mounted) return;
    await show(context, userId);
  }

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _controller = PageController();
  int _page = 0;
  static const int _count = 5;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (widget.persist) await OnboardingService.markSeen(widget.userId);
    if (mounted) Navigator.of(context).maybePop();
  }

  void _next() {
    if (_page >= _count - 1) {
      unawaited(_finish());
      return;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  void _push(Widget w) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => w));

  Future<void> _run(Future<void> Function()? override, Future<void> Function() d) =>
      (override ?? d)();

  List<_PageData> _pages() => <_PageData>[
        const _PageData(
          icon: OrbIcons.home,
          title: 'Welcome to Orbitly',
          body: 'Orbitly helps the people in your circles see where everyone is and keep '
              'each other safe.\n\nYour location goes only to your own server '
              'and the circle you choose to share with. No one else sees it.',
        ),
        _PageData(
          icon: OrbIcons.pin,
          title: 'Share your location',
          body: 'Choose precise location, and when asked, "Allow all the '
              'time". That lets Orbitly keep your place up to date in the '
              'background, so your people still see you when the app is '
              'closed.',
          actions: <_Action>[
            _Action(
              'Allow location',
              OrbIcons.pin,
              () => _run(
                widget.requestLocation,
                () => PermissionService.request(OnboardingPermission.location)
                    .then((_) {}),
              ),
            ),
          ],
        ),
        _PageData(
          icon: OrbIcons.bell,
          title: 'Alerts and background updates',
          body: 'Turn on notifications to hear about check-ins, arrivals and '
              'emergencies. On Android, also let Orbitly run freely in the '
              'background (the "Background updates" setting) so updates are '
              'not paused to save battery.',
          actions: <_Action>[
            _Action(
              'Allow notifications',
              OrbIcons.bell,
              () => _run(
                widget.requestNotifications,
                () => PermissionService.request(
                        OnboardingPermission.notifications)
                    .then((_) {}),
              ),
            ),
            if (widget.openBatterySettings != null ||
                BatteryOptimizationService.isSupported)
              _Action(
                'Background updates',
                OrbIcons.battery,
                () => _run(
                  widget.openBatterySettings,
                  () => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => const KeepAliveScreen())),
                ),
              ),
          ],
        ),
        _PageData(
          icon: OrbIcons.people,
          title: 'Your circle',
          body: 'A circle is the group of people you share with. Create one, '
              'or join one with an invite code or QR code. Then invite '
              'someone so they can share back.',
          list: true,
          actions: <_Action>[
            _Action(
              'Create a circle',
              OrbIcons.plus,
              () async =>
                  (widget.openCreate ?? () => _push(const CreateCircleScreen()))(),
            ),
            _Action(
              'Join with a code',
              OrbIcons.qr,
              () async =>
                  (widget.openJoin ?? () => _push(const JoinCircleScreen()))(),
            ),
            _Action(
              'Invite someone',
              OrbIcons.personAdd,
              () async =>
                  (widget.openInvite ?? () => _push(const InviteScreen()))(),
            ),
          ],
        ),
        const _PageData(
          icon: OrbIcons.shieldCheck,
          title: 'Check in and get help',
          body: 'Tap Check in under the map to let your '
              'circle know you are okay. In an emergency, tap SOS next to it, or open the Safety tab '
              'and use SOS to alert everyone in your circle at once.\n\nYou '
              'can replay this walkthrough any time from Settings.',
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final List<_PageData> pages = _pages();
    final bool last = _page == _count - 1;
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kContentMaxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: EdgeInsets.fromLTRB(AppSpace.gutter, dsPageTop(context), AppSpace.gutter, 0),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: DsButton.text(label: 'Skip', padding: AppSpace.md, onPressed: _finish),
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: _count,
                    onPageChanged: (int i) => setState(() => _page = i),
                    itemBuilder: (BuildContext c, int i) => _PageView(data: pages[i]),
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                Center(child: DsPageDots(count: _count, index: _page)),
                Padding(
                  padding: EdgeInsets.fromLTRB(AppSpace.gutter, AppSpace.xl, AppSpace.gutter, dsPageBottom(context)),
                  child: DsButton(label: last ? 'Done' : 'Next', onPressed: _next),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Action {
  const _Action(this.label, this.icon, this.onTap);
  final String label;
  final IconData icon;
  final Future<void> Function() onTap;
}

class _PageData {
  const _PageData({
    required this.icon,
    required this.title,
    required this.body,
    this.actions = const <_Action>[],
    this.list = false,
  });
  final IconData icon;
  final String title;
  final String body;
  final List<_Action> actions;

  /// The actions go somewhere: a list card with chevrons instead of buttons.
  final bool list;
}

class _PageView extends StatelessWidget {
  const _PageView({required this.data});
  final _PageData data;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpace.gutter, 44, AppSpace.gutter, AppSpace.md),
      children: dsSpaced(<Widget>[
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DsHeroIcon(data.icon, size: 98, iconSize: 44, round: false),
        ),
        const DsGap(24),
        DsTitle(data.title, style: AppType.pageTitle.copyWith(height: AppType.normalLine)),
        DsParagraph(data.body),
        if (data.list)
          DsRowGroup(
            metrics: DsRowMetrics.roomy,
            children: <Widget>[
              for (final _Action a in data.actions)
                DsListRow(
                  title: a.label,
                  leading: Icon(a.icon, size: 20, color: c.accentInk),
                  chevron: true,
                  onTap: a.onTap,
                ),
            ],
          )
        else if (data.actions.isNotEmpty) ...<Widget>[
          const DsGap(20),
          for (int i = 0; i < data.actions.length; i++) ...<Widget>[
            if (i > 0) const DsGap(AppSpace.s10),
            DsButton.secondary(label: data.actions[i].label, icon: data.actions[i].icon, onPressed: data.actions[i].onTap),
          ],
        ],
      ], AppSpace.md),
    );
  }
}
