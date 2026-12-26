import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../services/api_client.dart';
import '../services/background_location_service.dart';
import '../services/battery_optimization_service.dart';
import '../services/diagnostics/diag_model.dart';
import '../services/diagnostics/diagnostics_probe.dart';
import '../services/diagnostics/diagnostics_reporter.dart';
import '../services/offline/offline_sync.dart';
import '../services/location_sharing_service.dart';
import '../services/permission_service.dart';
import '../services/storage_event_log.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/settings_parts.dart';
import 'encryption_keys_screen.dart';
import 'notification_settings_screen.dart';
import 'self_test_screen.dart';
import 'server_config_screen.dart';

/// "Why isn't my phone reporting?" Runs every check on the phone, explains the
/// result in plain language and offers a one-tap fix. The copied report holds
/// no locations and no tokens.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key, this.collect});

  /// Test seam: supplies facts instead of probing the phone.
  final Future<DiagFacts> Function()? collect;

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> with WidgetsBindingObserver {
  DiagFacts? _facts;
  List<DiagCheck> _checks = const <DiagCheck>[];
  bool _busy = true;

  /// Sign-in and key storage events (reason codes only), newest last.
  List<String> _storageEvents = const <String>[];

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

  /// Coming back from a system settings page: re-check so the fix shows up.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) unawaited(_run());
  }

  Future<void> _run() async {
    setState(() => _busy = true);
    DiagFacts facts;
    try {
      if (widget.collect != null) {
        facts = await widget.collect!();
      } else {
        String version = '';
        try {
          final PackageInfo info = await PackageInfo.fromPlatform();
          version = '${info.version}+${info.buildNumber}';
        } catch (_) {}
        facts = await DiagnosticsProbe.collect(version: PackageVersion(version));
        // Share the phone-side state with the server for the admin fleet page.
        unawaited(DiagnosticsReporter.report(facts, force: true));
      }
    } catch (_) {
      facts = DiagFacts(now: DateTime.now().toUtc());
    }
    // The test seam supplies facts only; the event log is read from the phone.
    final List<String> events = widget.collect != null ? const <String>[] : await StorageEventLog.instance.events();
    if (!mounted) return;
    setState(() {
      _storageEvents = events;
      _facts = facts;
      _checks = evaluateDiagnostics(facts);
      _busy = false;
    });
  }

  void _push(Widget w) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => w));

  Future<void> _fix(DiagFixKind kind) async {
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
      case DiagFixKind.openServerSettings:
        _push(const ServerConfigScreen(allowCancel: true));
      case DiagFixKind.signIn:
        ApiClient.onSessionExpired?.call();
      case DiagFixKind.sendQueue:
        setState(() => _busy = true);
        await OfflineSync.flushAll();
        await _run();
      case DiagFixKind.openPushSettings:
        _push(const NotificationSettingsScreen());
      case DiagFixKind.openEncryption:
        _push(const EncryptionKeysScreen());
      case DiagFixKind.runSelfTest:
        _push(const SelfTestScreen());
      case DiagFixKind.startTracking:
        await LocationSharingService.setEnabled(true);
        if (!kIsWeb) {
          try {
            await BackgroundLocationService.start();
          } catch (_) {}
        }
        await _run();
    }
  }

  Future<void> _copy() async {
    final DiagFacts? f = _facts;
    if (f == null) return;
    final String storage = widget.collect != null ? '' : await StorageEventLog.instance.render();
    await Clipboard.setData(ClipboardData(text: buildDiagnosticReport(f, _checks, storageEvents: storage)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied. The report has no locations or tokens.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<DiagCheck> bad = _checks.where((DiagCheck c) => c.status == DiagStatus.fail).toList();
    final List<DiagCheck> warn = _checks.where((DiagCheck c) => c.status == DiagStatus.warn).toList();
    final List<DiagCheck> info = _checks.where((DiagCheck c) => c.status == DiagStatus.info).toList();
    final List<DiagCheck> ok = _checks.where((DiagCheck c) => c.status == DiagStatus.pass).toList();
    final DateTime now = _facts?.now ?? DateTime.now().toUtc();
    final Widget again = DsPillButton(
      label: 'Run again',
      icon: OrbIcons.refreshLoop,
      height: 52,
      fontSize: 16,
      onPressed: _busy ? null : _run,
    );
    final Widget copy = DsPillButton.secondary(
      label: 'Copy report',
      height: 52,
      onPressed: _facts == null ? null : _copy,
    );
    return DsScreen(
      title: 'Diagnostics',
      backSize: 46,
      gap: AppSpace.s10,
      topGap: AppSpace.s10,
      bottomPadding: AppSpace.xxl,
      actions: settingsLargeText(context)
          ? <Widget>[again, copy]
          : <Widget>[
              Row(children: <Widget>[
                Expanded(child: again),
                const SizedBox(width: AppSpace.s10),
                Expanded(child: copy),
              ]),
            ],
      children: <Widget>[
        if (_busy && _facts == null)
          const Padding(
            padding: EdgeInsets.all(AppSpace.xxl),
            child: Center(child: CircularProgressIndicator()),
          )
        else ...<Widget>[
          _Summary(status: overallStatus(_checks), failures: bad.length, warnings: warn.length, busy: _busy),
          if (bad.isNotEmpty || warn.isNotEmpty) ...<Widget>[
            const DsSectionHeader('Needs attention'),
            for (final DiagCheck c in <DiagCheck>[...bad, ...warn])
              DiagCheckCard(check: c, onFix: _fix, margin: EdgeInsets.zero),
          ],
          // Not wrong, but worth reading (a phone maker's own sleep lists, a check that could not run).
          if (info.isNotEmpty) ...<Widget>[
            const DsSectionHeader('Good to know'),
            for (final DiagCheck c in info) DiagCheckCard(check: c, onFix: _fix, margin: EdgeInsets.zero),
          ],
          if (ok.isNotEmpty) ...<Widget>[
            const DsSectionHeader('Working'),
            DsRowGroup(children: <Widget>[
              for (final DiagCheck c in ok) _WorkingRow(check: c, value: _shortValue(c, _facts, now), onFix: _fix),
            ]),
          ],
          DsRowGroup(children: <Widget>[
            DsListRow(
              title: 'Self-test',
              subtitle: 'Send a test position and alert',
              info: 'Uploads a test position, checks encryption and sends a test alert, so you can see the whole path works.',
              chevron: true,
              onTap: () => _push(const SelfTestScreen()),
            ),
            _StorageEvents(events: _storageEvents),
          ]),
          const DsFootnote(
            'These checks run on this phone. Only a real walk with the screen off proves tracking works. '
            'The copied report has no locations or tokens.',
          ),
          // Room for the pinned buttons so the last item is never covered.
          const SizedBox(key: Key('diag-bottom-pad'), height: AppSpace.xs),
        ],
      ],
    );
  }
}

/// "4 min ago", for the end of a row.
String _shortAgo(Duration d) {
  if (d.inSeconds < 90) return 'Just now';
  if (d.inMinutes < 90) return '${d.inMinutes} min ago';
  if (d.inHours < 48) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

/// The two or three words at the end of a working row. The full sentence of the check opens on tap.
String _shortValue(DiagCheck c, DiagFacts? f, DateTime now) {
  switch (c.id) {
    case 'sharing':
    case 'location_service':
      return 'On';
    case 'location_permission':
      return 'All the time';
    case 'precise':
    case 'notifications':
      return 'Allowed';
    case 'battery':
      return 'Not restricted';
    case 'standby_bucket':
      return 'Not held back';
    case 'network':
      return 'Online';
    case 'server':
      final String host = f?.serverHost ?? '';
      return host.isEmpty ? 'Signed in' : 'Signed in · $host';
    case 'last_upload':
      final DateTime? last = f?.lastReportAt ?? f?.lastSeenAt;
      return last == null ? 'Received' : _shortAgo(now.difference(last));
    case 'outbox':
      final int waiting = f?.outboxPending ?? 0;
      return waiting == 0 ? 'Nothing waiting' : '$waiting waiting';
    case 'push':
      final DateTime? ok = f?.lastPushOkAt;
      return ok == null ? 'Registered' : 'Delivered ${_shortAgo(now.difference(ok)).toLowerCase()}';
    case 'clock':
      return 'Matches server';
    case 'background_service':
      return 'Running';
    case 'vault':
      return 'Work while locked';
    case 'private_delivery':
      return 'Encrypted and sent';
    case 'backup-exclusion':
      return 'Not in backups';
  }
  return 'OK';
}

/// Shorter names of a few checks in the one-line "Working" list; the copied report keeps the full ones.
String _shortTitle(DiagCheck c) => switch (c.id) {
      'last_upload' => 'Last upload received',
      'background_service' => 'Background tracking',
      _ => c.title,
    };

/// One check that passed: a tick, its name and what was found. Tap it for the whole sentence.
class _WorkingRow extends StatelessWidget {
  const _WorkingRow({required this.check, required this.value, required this.onFix});

  final DiagCheck check;
  final String value;
  final Future<void> Function(DiagFixKind) onFix;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final double side = DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg;
    // Earlier than the other rows: name, answer and button on one line leave no room for a word of the name.
    final bool large = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.15;
    final Widget name = Text(_shortTitle(check), style: AppType.text.copyWith(height: 18 / 14, color: c.text));
    final Widget found = Text(
      value,
      textAlign: large ? TextAlign.start : TextAlign.end,
      style: AppType.helper.copyWith(color: c.muted),
    );
    return Semantics(
      container: true,
      child: InkWell(
        onTap: () => showInfoSheet(context, title: check.title, body: check.detail),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: side, vertical: large ? AppSpace.sm : 0),
            child: Row(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child:
                      Icon(OrbIcons.checkMark, size: 18, color: c.accentInk, semanticLabel: statusLabel(check.status)),
                ),
                const SizedBox(width: AppSpace.s10),
                Expanded(
                  child: large
                      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[name, found])
                      : name,
                ),
                if (!large) ...<Widget>[
                  const SizedBox(width: AppSpace.s10),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.48),
                    child: found,
                  ),
                ],
                for (final DiagFix fix in <DiagFix?>[check.fix, check.secondaryFix].nonNulls) ...<Widget>[
                  const SizedBox(width: AppSpace.s10),
                  DsPillButton.text(
                    label: switch (fix.kind) {
                      DiagFixKind.runSelfTest => 'Test',
                      DiagFixKind.sendQueue => 'Send',
                      _ => 'Open',
                    },
                    semanticLabel: fix.label,
                    fontSize: 13,
                    radius: AppRadius.tile,
                    padding: AppSpace.s10,
                    color: c.accentInk,
                    onPressed: () => onFix(fix.kind),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Color statusColor(DiagStatus s) {
  switch (s) {
    case DiagStatus.pass:
      return AppColors.statusGreen;
    case DiagStatus.warn:
      return AppColors.statusOrange;
    case DiagStatus.fail:
      return AppColors.statusRed;
    case DiagStatus.info:
      return AppColors.statusGrey;
  }
}

IconData statusIcon(DiagStatus s) {
  switch (s) {
    case DiagStatus.pass:
      return Icons.check_circle;
    case DiagStatus.warn:
      return Icons.error_outline;
    case DiagStatus.fail:
      return Icons.cancel;
    case DiagStatus.info:
      return Icons.info_outline;
  }
}

String statusLabel(DiagStatus s) {
  switch (s) {
    case DiagStatus.pass:
      return 'OK';
    case DiagStatus.warn:
      return 'Check';
    case DiagStatus.fail:
      return 'Problem';
    case DiagStatus.info:
      return 'Info';
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.status, required this.failures, required this.warnings, required this.busy});
  final DiagStatus status;
  final int failures;
  final int warnings;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final String headline = switch (status) {
      DiagStatus.pass => 'Everything looks right',
      DiagStatus.warn => 'A few things to check',
      _ => 'Your phone is probably not reporting',
    };
    final String sub = failures + warnings == 0
        ? 'Every check passed.'
        : '${failures == 0 ? '' : '$failures problem${failures == 1 ? '' : 's'}'}'
            '${failures > 0 && warnings > 0 ? ' and ' : ''}'
            '${warnings == 0 ? '' : '$warnings to check'}. Fix the first one and run again.';
    final DsColors c = DsColors.of(context);
    final bool good = status == DiagStatus.pass || status == DiagStatus.info;
    final Color text = good ? c.accentSoftText : c.warningText;
    final Color ink = good ? c.accentInk : c.warningAccent;
    return Semantics(
      container: true,
      liveRegion: true,
      label: '$headline. $sub',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.lg),
        decoration: BoxDecoration(
          color: good ? Color.alphaBlend(c.accentSoft, c.card) : c.warningSoft,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: good ? c.accentInk.withValues(alpha: 0.3) : c.warningBorder),
        ),
        child: Row(
          children: <Widget>[
            busy
                ? SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 3, color: ink))
                : Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Icon(good ? OrbIcons.checkCircle : OrbIcons.warningPlain, size: 30, color: ink),
                  ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Transform.translate(
                    offset: const Offset(0, -1),
                    child: Text(headline, style: AppType.heading.copyWith(height: 24 / 18, color: text)),
                  ),
                  Text(sub, style: AppType.secondary.copyWith(height: 19 / 13, color: text)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One check as a card: status, the explanation and the one-tap fix buttons. Also used by the "Keep tracking alive"
/// checklist.
class DiagCheckCard extends StatelessWidget {
  const DiagCheckCard({
    super.key,
    required this.check,
    required this.onFix,
    this.margin = const EdgeInsets.symmetric(vertical: AppSpace.xs),
  });
  final DiagCheck check;
  final Future<void> Function(DiagFixKind) onFix;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final (Color ink, IconData icon) = switch (check.status) {
      DiagStatus.fail => (c.dangerAccent, OrbIcons.errorCircle),
      DiagStatus.warn => (c.warningAccent, OrbIcons.warningPlain),
      DiagStatus.pass => (c.accentInk, OrbIcons.checkMark),
      DiagStatus.info => (c.muted, OrbIcons.info),
    };
    final List<DiagFix> fixes = <DiagFix?>[check.fix, check.secondaryFix].nonNulls.toList();
    final bool large = settingsLargeText(context);
    final Widget pill = Container(
      padding: const EdgeInsets.fromLTRB(9, 2, 9, 3),
      decoration: BoxDecoration(
        border: Border.all(color: ink),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        statusLabel(check.status),
        style: AppType.caption
            .copyWith(height: AppType.normalLine, fontWeight: FontWeight.w700, color: ink),
      ),
    );
    return Padding(
      padding: margin,
      child: CustomPaint(
        painter: _EdgeCardPainter(fill: c.card, line: c.border, edge: ink),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 15, 15, 15),
          child: DsSurface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Padding(padding: const EdgeInsets.only(bottom: 4), child: Icon(icon, color: ink, size: 20)),
                    const SizedBox(width: AppSpace.sm),
                    Expanded(child: Text(check.title, style: AppType.body.copyWith(color: c.text))),
                    if (!large) ...<Widget>[const SizedBox(width: AppSpace.sm), pill],
                  ],
                ),
                // Beside the title a big pill would break the words of the title.
                if (large) ...<Widget>[const SizedBox(height: AppSpace.xs), pill],
                const SizedBox(height: AppSpace.sm),
                Text(check.detail, style: AppType.secondary.copyWith(height: 19 / 13, color: c.textSecondary)),
                if (fixes.isNotEmpty) ...<Widget>[
                  const SizedBox(height: AppSpace.sm),
                  Wrap(
                    spacing: AppSpace.sm,
                    runSpacing: AppSpace.sm,
                    children: <Widget>[
                      for (final DiagFix f in fixes)
                        DsPillButton.small(label: f.label, padding: 15, onPressed: () => onFix(f.kind)),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A card whose left edge is a 4 dp band in [edge] that thins out around the corners, as a CSS `border-left`
/// does on a rounded box. Flutter's own borders cannot mix widths with a radius.
class _EdgeCardPainter extends CustomPainter {
  const _EdgeCardPainter({required this.fill, required this.line, required this.edge});

  final Color fill;
  final Color line;
  final Color edge;

  static const double _band = 4;
  static const double _r = AppRadius.lg;

  @override
  void paint(Canvas canvas, Size size) {
    final RRect outer = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(_r));
    final RRect inner = RRect.fromRectAndCorners(
      Rect.fromLTRB(_band, 1, size.width - 1, size.height - 1),
      topLeft: const Radius.elliptical(_r - _band, _r - 1),
      bottomLeft: const Radius.elliptical(_r - _band, _r - 1),
      topRight: const Radius.circular(_r - 1),
      bottomRight: const Radius.circular(_r - 1),
    );
    canvas.drawRRect(outer, Paint()..color = fill);
    final Path frame = Path.combine(PathOperation.difference, Path()..addRRect(outer), Path()..addRRect(inner));
    // The two colours meet on the line from the outer corner through the inner one.
    final Path left = Path()
      ..moveTo(0, 0)
      ..lineTo(_r, _r / _band)
      ..lineTo(_r, size.height - _r / _band)
      ..lineTo(0, size.height)
      ..close();
    canvas
      ..drawPath(Path.combine(PathOperation.difference, frame, left), Paint()..color = line)
      ..drawPath(Path.combine(PathOperation.intersect, frame, left), Paint()..color = edge);
  }

  @override
  bool shouldRepaint(_EdgeCardPainter old) => fill != old.fill || line != old.line || edge != old.edge;
}

/// The sign-in and key storage event log (Diagnostics): every storage read or
/// decrypt failure, fallback, archive, migration and sign-out cause, as reason
/// codes. Collapsed by default; included in the copied report.
class _StorageEvents extends StatelessWidget {
  const _StorageEvents({required this.events});
  final List<String> events;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final double side = DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg;
    return SettingsExpandRow(
      key: const Key('diag-storage-events'),
      title: 'Sign-in and key storage',
      subtitle: events.isEmpty ? 'No storage events recorded' : '${events.length} recent events (no secrets)',
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(side, 0, side, AppSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (events.isEmpty)
                Text(
                  'Nothing went wrong with stored sign-in or keys.',
                  style: AppType.helper.copyWith(height: 1.5, color: c.muted),
                ),
              for (final String e in events.reversed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(e, style: AppType.mono.copyWith(fontSize: 12, color: c.textSecondary)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
