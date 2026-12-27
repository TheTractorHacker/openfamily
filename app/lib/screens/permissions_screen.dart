import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/battery_optimization_service.dart';
import '../services/permission_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'create_or_join_circle_screen.dart';
import 'app_shell.dart';

/// Walks the user through the onboarding permissions — location ("Always
/// Allow" for background tracking), notifications, and (on supported devices)
/// motion & fitness — explaining WHY each is needed (privacy-first).
class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

/// One permission step: what to request, its icon, and the "why" copy.
class _PermissionStep {
  const _PermissionStep({
    this.permission,
    required this.icon,
    required this.title,
    required this.why,
    required this.consequence,
    required this.buttonLabel,
    this.optional = false,
    this.battery = false,
    this.hint,
  });

  /// Null for the battery step, which is not a runtime permission.
  final OnboardingPermission? permission;
  final IconData icon;
  final String title;
  final String why;
  final String consequence;
  final String buttonLabel;

  /// Whether this permission is optional (motion & fitness is only requested
  /// on devices that support it, and is clearly marked optional).
  final bool optional;

  /// What to pick in the system question, in a blue box under the words.
  final String? hint;

  /// The Android battery-optimization exemption step.
  final bool battery;
}

class _PermissionsScreenState extends State<PermissionsScreen> {
  final List<_PermissionStep> _steps = <_PermissionStep>[];
  final List<PermissionState?> _states = <PermissionState?>[];

  int _index = 0;
  bool _requesting = false;

  @override
  void initState() {
    super.initState();
    // Location and notifications are always requested. Motion & fitness is
    // added asynchronously only on devices that support it (iOS, or Android
    // with Google Play Services available).
    _steps.addAll(_baseSteps());
    _states.addAll(List<PermissionState?>.filled(_steps.length, null));
    _loadMotionStep();
  }

  static List<_PermissionStep> _baseSteps() => <_PermissionStep>[
        const _PermissionStep(
          permission: OnboardingPermission.location,
          icon: OrbIcons.pin,
          title: 'Location access',
          why: 'Orbitly collects and sends your precise location to your '
              'configured server to enable family location sharing, location '
              'history, and arrival and departure alerts, even when the app '
              'is closed or not in use. Your family members and server '
              'administrator can view shared locations.',
          hint: 'Choose "Always Allow" to enable background location sharing.',
          consequence:
              'Without "Always Allow", background tracking won\'t work. '
              'Your family won\'t see your location when the app is closed.',
          buttonLabel: 'Allow Location',
        ),
        const _PermissionStep(
          permission: OnboardingPermission.notifications,
          icon: OrbIcons.bell,
          title: 'Notifications',
          why: 'Get gentle alerts when family members arrive at or leave saved '
              'places, and critical alerts in an emergency. We only send what '
              'matters — never marketing.',
          consequence: 'Without notifications, you won\'t get arrival or '
              'departure alerts, or emergency alerts.',
          buttonLabel: 'Allow Notifications',
        ),
      ];

  static const _PermissionStep _motionStep = _PermissionStep(
    permission: OnboardingPermission.motion,
    icon: OrbIcons.walk,
    title: 'Motion & Fitness',
    why: 'Detects when you\'re driving, biking, or walking so your '
        'family sees how you\'re moving — without draining your battery '
        'with constant GPS.',
    consequence: 'Without motion & fitness, the app can\'t tell when '
        'you\'re driving, biking, or walking.',
    buttonLabel: 'Allow Motion',
    optional: true,
  );

  static const _PermissionStep _batteryStep = _PermissionStep(
    icon: OrbIcons.batteryCharging,
    title: 'Keep updates flowing',
    why: 'Phones put apps to sleep to save battery, which can pause your '
        'location updates when the app is closed. Allowing Orbitly to run in '
        'the background keeps your family\'s map fresh. It only uses '
        'a little extra battery. If your phone shows a list instead, set '
        'Orbitly to Unrestricted under Settings > Apps > Orbitly > Battery.',
    consequence: 'Without this, your location may go stale while the app is '
        'in the background on some phones.',
    buttonLabel: 'Open battery settings',
    optional: true,
    battery: true,
  );

  /// Adds the motion & fitness step only on devices that support it.
  Future<void> _loadMotionStep() async {
    final bool supported = await PermissionService.supportsMotion();
    if (!mounted) return;
    setState(() {
      if (supported) {
        _steps.add(_motionStep);
        _states.add(null);
      }
      if (BatteryOptimizationService.isSupported) {
        _steps.add(_batteryStep);
        _states.add(null);
      }
    });
  }

  bool get _isLast => _index == _steps.length - 1;

  Future<void> _allow() async {
    if (_requesting) return;
    setState(() => _requesting = true);
    final _PermissionStep step = _steps[_index];
    final PermissionState state;
    if (step.battery) {
      // Not a runtime permission: open the system page and move on. The user
      // makes the final choice there.
      final bool opened = await BatteryOptimizationService.openSettings();
      state = opened ? PermissionState.granted : PermissionState.denied;
    } else {
      state = await PermissionService.request(step.permission!);
    }
    if (!mounted) return;
    setState(() {
      _states[_index] = state;
      _requesting = false;
    });
    _advance();
  }

  Future<void> _notNow() async {
    final _PermissionStep step = _steps[_index];
    final bool? skip = await showDsDialog<bool>(
      context,
      builder: (BuildContext context) => DsDialog(
        title: 'Skip ${step.title}?',
        message: step.consequence,
        insetPadding: const EdgeInsets.all(AppSpace.xxl),
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xl, AppSpace.lg, AppSpace.lg),
        actions: <Widget>[
          DsButton(label: 'Enable', onPressed: () => Navigator.of(context).pop(false)),
          DsButton.secondary(label: 'Skip anyway', onPressed: () => Navigator.of(context).pop(true)),
        ],
        children: const <Widget>[DsParagraph('You can enable it later in Settings.', small: true)],
      ),
    );
    // Back (or a tap beside the question) answers neither: stay on this step.
    if (!mounted || skip == null) return;
    if (skip) {
      _advance();
    } else {
      await _allow();
    }
  }

  void _advance() {
    if (_isLast) {
      _finish();
      return;
    }
    setState(() => _index++);
  }

  /// Back shows the permission before this one.
  void _previous() {
    if (_requesting || _index == 0) return;
    setState(() => _index--);
  }

  /// Decided from the circles, not the family: someone who signed up with a circle invite has no family but did
  /// join. Only the server's own empty list means "no circle yet"; any failure goes to the map, which has its own
  /// way to join or create one.
  Future<void> _finish() async {
    bool noCircle = false;
    try {
      final dynamic circles = await ApiClient.get('/circles');
      noCircle = circles is List && circles.isEmpty;
    } on SessionExpiredException {
      return; // the app root already shows the login screen
    } catch (_) {}
    if (!mounted) return;
    if (noCircle) {
      unawaited(Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const CreateOrJoinCircleScreen()),
      ));
    } else {
      unawaited(Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const AppShell()),
        (route) => false,
      ));
    }
  }

  /// Whether the current step needs the user to open system Settings to grant
  /// the permission (the OS won't show a prompt again).
  ///
  /// Two cases:
  /// 1. The permission was permanently denied (the OS refuses to re-prompt).
  /// 2. On iOS 13+, the "Always" location request returns `denied` (NOT
  ///    `permanentlyDenied`) because the OS no longer shows an inline "Always"
  ///    prompt — the user must manually choose "Always" in Settings. Without
  ///    this, the "Open Settings" button never appears and background tracking
  ///    silently fails.
  bool _needsManualSettingsFor(int index) {
    final PermissionState? state = _states[index];
    if (state == PermissionState.permanentlyDenied) return true;
    if (state == PermissionState.denied &&
        _steps[index].permission == OnboardingPermission.location &&
        defaultTargetPlatform == TargetPlatform.iOS) {
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final _PermissionStep step = _steps[_index];
    final PermissionState? state = _states[_index];
    final bool manual = _needsManualSettingsFor(_index);
    final bool granted = state == PermissionState.granted;
    final bool denied = state != null && !granted;
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) _previous();
      },
      child: DsScreen(
        title: 'Permissions',
        backSize: 46,
        onBack: _index == 0 ? null : _previous,
        step: 2,
        totalSteps: 6,
        topGap: 20,
        // A new list per step, so each one starts at the top.
        listKey: ValueKey<int>(_index),
        actions: <Widget>[
          DsBusyButton(label: step.buttonLabel, busy: _requesting, onPressed: _allow),
          // When the OS won't prompt again, offer a direct path to system settings.
          if (manual)
            DsButton.secondary(
              label: 'Open Settings',
              icon: OrbIcons.gear,
              onPressed: _requesting ? null : () => PermissionService.openSettings(),
            ),
          DsButton.secondary(
            label: step.optional ? 'Skip (optional)' : 'Not now',
            onPressed: _requesting ? null : _notNow,
          ),
        ],
        children: <Widget>[
          Semantics(
            label: 'Permission ${_index + 1} of ${_steps.length}',
            excludeSemantics: true,
            child: DsPageDots(count: _steps.length, index: _index),
          ),
          const DsGap(24),
          Center(
            child: DsHeroIcon(granted ? OrbIcons.checkW24 : step.icon, size: 98, iconSize: 44, round: false),
          ),
          const DsGap(20),
          DsTitle(step.title, style: AppType.pageTitle, center: true),
          if (step.optional || granted || denied)
            DsChipRow(
              alignment: WrapAlignment.center,
              children: <Widget>[
                if (step.optional) const DsBadge('Optional'),
                if (granted) const DsBadge('Allowed', icon: OrbIcons.check, tone: DsBadgeTone.accent),
                if (denied) const DsBadge('Not allowed yet', icon: OrbIcons.warningSlim, tone: DsBadgeTone.warning),
              ],
            ),
          DsParagraph(step.why, center: true),
          if (step.hint != null) DsNotice(message: step.hint!),
          if (denied)
            DsMessage(
              state == PermissionState.permanentlyDenied
                  ? 'This permission is blocked. Tap "Open Settings" below to enable it.'
                  : manual
                      ? 'On iOS, choose "Always Allow" in Settings to enable '
                          'background tracking. Tap "Open Settings" below.'
                      : 'You can enable this later in Settings.',
              tone: DsTone.info,
              topGap: 0,
            ),
        ],
      ),
    );
  }
}
