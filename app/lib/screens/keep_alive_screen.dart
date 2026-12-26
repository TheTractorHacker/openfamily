import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../services/background_location_service.dart';
import '../services/battery_optimization_service.dart';
import '../services/diagnostics/diag_model.dart';
import '../services/diagnostics/diagnostics_probe.dart';
import '../services/diagnostics/keep_alive.dart';
import '../services/location_sharing_service.dart';
import '../services/permission_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'diagnostics_screen.dart' show statusLabel;

/// "Keep tracking alive": the settings that decide whether Android lets Orbitly keep reporting with the screen off,
/// each with its live state and a one-tap fix. Re-checks every time the app comes back from a settings page.
///
/// Orbitly cannot make Android keep it alive; it can only be exempt wherever the user can allow that and say, live,
/// when something is not. This screen is that. It reads the same facts as Diagnostics ([evaluateKeepAlive]).
class KeepAliveScreen extends StatefulWidget {
  const KeepAliveScreen({super.key, this.collect, this.onFix});

  /// Test seam: supplies facts instead of probing the phone.
  final Future<DiagFacts> Function()? collect;

  /// Test seam: replaces the system calls a fix button makes.
  final Future<void> Function(DiagFixKind kind)? onFix;

  @override
  State<KeepAliveScreen> createState() => _KeepAliveScreenState();
}

class _KeepAliveScreenState extends State<KeepAliveScreen> with WidgetsBindingObserver {
  List<DiagCheck> _checks = const <DiagCheck>[];
  DiagFacts? _facts;
  bool _busy = true;
  bool _again = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_run());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Coming back from a system settings page: re-check so the change shows.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_run());
  }

  Future<void> _run() async {
    if (_busy && _facts != null) {
      // A check is running: run once more when it ends, so a change made meanwhile is not missed.
      _again = true;
      return;
    }
    if (mounted) setState(() => _busy = true);
    DiagFacts? facts;
    try {
      if (widget.collect != null) {
        facts = await widget.collect!();
      } else {
        String version = '';
        try {
          final PackageInfo info = await PackageInfo.fromPlatform();
          version = '${info.version}+${info.buildNumber}';
        } catch (_) {}
        facts = await DiagnosticsProbe.collect(version: PackageVersion(version), light: true, withTracking: true);
      }
    } catch (_) {
      // Not guessed: default facts would read as "sharing on, nothing wrong".
      facts = null;
    }
    if (!mounted) return;
    setState(() {
      _failed = facts == null;
      if (facts != null) {
        _facts = facts;
        _checks = evaluateKeepAlive(facts);
      }
      _busy = false;
    });
    if (_again) {
      _again = false;
      unawaited(_run());
    }
  }

  Future<void> _fix(DiagFixKind kind) async {
    if (widget.onFix != null) {
      await widget.onFix!(kind);
      return;
    }
    switch (kind) {
      case DiagFixKind.openAppSettings:
        await PermissionService.openSettings();
      case DiagFixKind.requestLocation:
        final PermissionState s = await PermissionService.request(OnboardingPermission.location);
        if (s == PermissionState.permanentlyDenied) await PermissionService.openSettings();
        await _run();
      case DiagFixKind.requestNotifications:
        final PermissionState s = await PermissionService.request(OnboardingPermission.notifications);
        if (s == PermissionState.permanentlyDenied) await PermissionService.openSettings();
        await _run();
      case DiagFixKind.batterySettings:
        await BatteryOptimizationService.openSettings();
      case DiagFixKind.oemAutostart:
        final String? opened = await DiagnosticsProbe.openOemSettings('autostart');
        if (opened == null) await BatteryOptimizationService.openSettings();
      case DiagFixKind.oemBattery:
        final String? opened = await DiagnosticsProbe.openOemSettings('battery');
        if (opened == null) await BatteryOptimizationService.openSettings();
      case DiagFixKind.startTracking:
        await LocationSharingService.setEnabled(true);
        if (!kIsWeb) {
          try {
            await BackgroundLocationService.start();
          } catch (_) {}
        }
        await _run();
      case DiagFixKind.openServerSettings:
      case DiagFixKind.signIn:
      case DiagFixKind.sendQueue:
      case DiagFixKind.openPushSettings:
      case DiagFixKind.openEncryption:
      case DiagFixKind.runSelfTest:
        // Not part of this checklist.
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ({int fail, int warn}) n = keepAliveCounts(_checks);
    final bool android = _facts?.isAndroid ?? true;
    final List<DiagCheck> right = <DiagCheck>[
      for (final DiagCheck c in _checks)
        if (c.status == DiagStatus.pass && c.fix == null && c.secondaryFix == null) c,
    ];
    return DsScreen(
      title: 'Keep tracking alive',
      backSize: 46,
      pinActions: false,
      actions: <Widget>[
        DsButton.secondary(label: 'Check again', onPressed: _busy ? null : _run),
      ],
      children: <Widget>[
        if (_busy && _facts == null)
          const Padding(
            padding: EdgeInsets.all(AppSpace.xxl),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_failed && _facts == null)
          const DsNotice(
            key: Key('keep-alive-unreadable'),
            tone: DsNoticeTone.warning,
            icon: OrbIcons.warningSlim,
            message: 'Could not check this phone. Tap "Check again".',
          )
        else if (!android)
          const DsNotice(
            key: Key('keep-alive-not-android'),
            message: 'iPhones have no battery or sleep settings to change here. Allow location "Always" for '
                'Orbitly in the iPhone settings.',
          )
        else ...<Widget>[
          _Headline(failures: n.fail, warnings: n.warn, verdict: keepAliveVerdict(_checks, _facts ?? DiagFacts(now: DateTime.now().toUtc())), busy: _busy),
          const DsParagraph(
            'Android decides whether Orbitly may keep reporting when the app is closed. These are the settings '
            'you control. Orbitly also tries to restart itself, but Android only allows that when these are right.',
            small: true,
          ),
          for (final DiagCheck c in _checks)
            if (!right.contains(c)) _CheckCard(check: c, detail: _detail(c, _facts), onFix: _fix),
          if (right.isNotEmpty) ...<Widget>[
            const DsSectionHeader('Already right'),
            DsRowGroup(
              metrics: DsRowMetrics.event,
              children: <Widget>[
                for (final DiagCheck c in right)
                  MergeSemantics(
                    child: TileRow(
                      icon: OrbIcons.check,
                      done: true,
                      title: c.title,
                      subtitle: c.detail,
                      trailing: _StatusPill(c.status),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

/// Outline, icon and badge tone of a check that needs the user (or, for info, could not be read).
({Color line, Color accent, IconData icon, DsBadgeTone badge}) _look(DsColors c, DiagStatus s) => switch (s) {
      DiagStatus.fail => (line: c.dangerBorder, accent: c.dangerAccent, icon: OrbIcons.warningSlim, badge: DsBadgeTone.danger),
      DiagStatus.warn => (line: c.warningBorder, accent: c.warningAccent, icon: OrbIcons.warningSlim, badge: DsBadgeTone.warning),
      DiagStatus.info => (line: c.border, accent: c.infoAccent, icon: OrbIcons.infoDot, badge: DsBadgeTone.info),
      DiagStatus.pass => (line: c.border, accent: c.accentInk, icon: OrbIcons.check, badge: DsBadgeTone.neutral),
    };

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.status);
  final DiagStatus status;

  @override
  Widget build(BuildContext context) => _pill(DsBadge.colors(DsColors.of(context), _look(DsColors.of(context), status).badge));

  // 11 / 700, smaller than a [DsBadge].
  Widget _pill((Color, Color) tone) => Container(
        constraints: const BoxConstraints(minHeight: 24),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.s10, vertical: AppSpace.xxs),
        decoration: BoxDecoration(color: tone.$1, borderRadius: BorderRadius.circular(AppRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              statusLabel(status),
              style: AppType.helper.copyWith(fontSize: 11, height: AppType.normalLine, fontWeight: FontWeight.w700, color: tone.$2),
            ),
          ],
        ),
      );
}

/// What a check says here. "While using the app" is shorter than on the Diagnostics page.
String _detail(DiagCheck c, DiagFacts? f) => c.id == 'location_permission' && f?.locationPermission == 'while_in_use'
    ? 'Location is only allowed "while using the app". Orbitly stops reporting as soon as the app is closed. '
        'Set it to "Allow all the time".'
    : c.detail;

/// A check with something to do: what is wrong, in words, and the buttons that open the right place.
class _CheckCard extends StatelessWidget {
  const _CheckCard({required this.check, required this.detail, required this.onFix});
  final DiagCheck check;
  final String detail;
  final Future<void> Function(DiagFixKind) onFix;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final ({Color line, Color accent, IconData icon, DsBadgeTone badge}) look = _look(c, check.status);
    final DiagFix? first = check.fix;
    final DiagFix? second = check.secondaryFix;
    return DsSurface(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.s14),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: look.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(look.icon, color: look.accent, size: 20),
                const SizedBox(width: AppSpace.s10),
                Expanded(child: Text(check.title, style: AppType.body.copyWith(height: AppType.normalLine, color: c.text))),
                const SizedBox(width: AppSpace.s10),
                _StatusPill(check.status),
              ],
            ),
            const SizedBox(height: AppSpace.sm),
            DsParagraph(detail, small: true, color: c.textSecondary),
            if (first != null || second != null) const SizedBox(height: AppSpace.md),
            if (first != null)
              check.status == DiagStatus.fail
                  ? DsButton(label: first.label, height: 48, fontSize: 14, onPressed: () => onFix(first.kind))
                  : DsButton.secondary(label: first.label, height: 48, onPressed: () => onFix(first.kind)),
            if (first != null && second != null) const SizedBox(height: AppSpace.sm),
            if (second != null) DsButton.secondary(label: second.label, height: 48, onPressed: () => onFix(second.kind)),
          ],
        ),
      ),
    );
  }
}

class _Headline extends StatelessWidget {
  const _Headline({required this.failures, required this.warnings, required this.verdict, required this.busy});
  final int failures;
  final int warnings;
  final KeepAliveVerdict verdict;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final (DsNoticeTone tone, IconData icon) = switch (verdict) {
      KeepAliveVerdict.fail => (DsNoticeTone.danger, OrbIcons.warningSlim),
      KeepAliveVerdict.warn => (DsNoticeTone.warning, OrbIcons.warningSlim),
      KeepAliveVerdict.unread || KeepAliveVerdict.yourCheck => (DsNoticeTone.info, OrbIcons.infoDot),
      KeepAliveVerdict.ok => (DsNoticeTone.success, OrbIcons.checkCircle),
    };
    final String headline = switch (verdict) {
      KeepAliveVerdict.ok => 'Orbitly is set up to keep running',
      KeepAliveVerdict.yourCheck => 'Everything Orbitly can read is right',
      KeepAliveVerdict.unread => 'Some settings could not be read',
      KeepAliveVerdict.warn => 'Almost: a few things to check',
      KeepAliveVerdict.fail => 'Android may stop Orbitly when the app is closed',
    };
    final String counts = '${failures == 0 ? '' : '$failures to fix'}'
        '${failures > 0 && warnings > 0 ? ' and ' : ''}'
        '${warnings == 0 ? '' : '$warnings to check'}. Use the buttons below.';
    final String sub = switch (verdict) {
      KeepAliveVerdict.ok => 'Every setting you control is right.',
      KeepAliveVerdict.yourCheck => 'One check is yours: your phone maker\'s own sleep settings (see below).',
      KeepAliveVerdict.unread => 'Tap "Check again". Nothing is confirmed until every row below could be read.',
      _ => counts,
    };
    final DsColors c = DsColors.of(context);
    final Color accent = switch (tone) {
      DsNoticeTone.danger => c.dangerAccent,
      DsNoticeTone.warning => c.warningAccent,
      DsNoticeTone.info => c.infoAccent,
      _ => c.accentInk,
    };
    return DsNotice(
      key: const Key('keep-alive-headline'),
      tone: tone,
      showIcon: false,
      live: true,
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.s14),
      child: MergeSemantics(
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 26,
              height: 26,
              child: busy
                  ? CircularProgressIndicator(strokeWidth: 3, color: accent)
                  : Icon(icon, size: 26, color: accent),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(headline, style: const TextStyle(fontSize: 16, height: 20 / 16, fontWeight: FontWeight.w700)),
                  Text(sub, style: const TextStyle(height: 16 / 13)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
