import 'dart:async';

import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../screens/delivery_screen.dart';
import '../screens/diagnostics_screen.dart';
import '../screens/encryption_keys_screen.dart';
import '../services/api_client.dart';
import '../services/app_compat.dart';
import '../services/attention_service.dart';
import '../services/e2ee/e2ee_app.dart';
import '../services/e2ee/private_runtime.dart' show PrivateRuntime;
import '../services/offline/offline_sync.dart';
import '../services/offline/server_reachability.dart';
import '../services/server_config.dart';
import '../theme/app_theme.dart';
import 'add_server_sheet.dart';
import 'ds/ds.dart';
import 'server_prompts.dart';

/// Icon colour per severity, readable on a card in both themes.
Color attentionColor(BuildContext context, AttentionSeverity s) {
  final DsColors c = DsColors.of(context);
  return switch (s) {
    AttentionSeverity.critical => c.dangerLink,
    AttentionSeverity.warning => c.warningAccent,
    AttentionSeverity.info => c.infoAccent,
  };
}

/// The outline of a card, in the colour of its severity.
Color _attentionLine(DsColors c, AttentionSeverity s) => switch (s) {
      AttentionSeverity.critical => c.dangerBorder,
      AttentionSeverity.warning => c.warningBorder,
      AttentionSeverity.info => c.infoBorder,
    };

IconData attentionIcon(AttentionSeverity s) => s == AttentionSeverity.info ? OrbIcons.infoDot : OrbIcons.warning;

String attentionLabel(int n) => n == 1 ? '1 thing needs your attention' : '$n things need your attention';

/// The small status control of the top bar: a warning icon with a count, coloured
/// by the worst item, hidden when nothing needs attention. Tapping it opens the
/// "Needs your attention" sheet. [onMap] draws it as one of the map buttons.
class AttentionButton extends StatelessWidget {
  const AttentionButton({super.key, this.onMap = false, this.service, this.actions});

  final bool onMap;

  /// Defaults to [AttentionService.instance].
  final AttentionService? service;
  final AttentionActions? actions;

  @override
  Widget build(BuildContext context) {
    final AttentionService svc = service ?? AttentionService.instance;
    return ValueListenableBuilder<List<AttentionItem>>(
      valueListenable: svc,
      builder: (BuildContext context, List<AttentionItem> items, _) {
        final AttentionSeverity? worst = svc.worst;
        if (items.isEmpty || worst == null) return const SizedBox.shrink();
        final Color color = attentionColor(context, worst);
        final String label = attentionLabel(items.length);
        void open() => showAttentionSheet(context, service: svc, actions: actions ?? const AttentionActions());
        final DsColors c = DsColors.of(context);
        final Widget count = Text(
          items.length > 9 ? '9+' : '${items.length}',
          style: TextStyle(color: c.isDark ? const Color(0xFF0A0A0A) : Colors.white, fontWeight: FontWeight.w700),
        );
        if (onMap) {
          return Padding(
            padding: const EdgeInsets.only(right: AppSpace.sm),
            child: Badge(
              key: const Key('attention-button'),
              label: count,
              backgroundColor: color,
              offset: const Offset(-2, 2),
              child: DsMapButton(icon: attentionIcon(worst), tooltip: label, iconColor: color, onPressed: open),
            ),
          );
        }
        return Semantics(
          button: true,
          label: label,
          onTap: open,
          excludeSemantics: true,
          child: IconButton(
            key: const Key('attention-button'),
            tooltip: label,
            onPressed: open,
            // Clear of the small icon: on it, the count hid the "i".
            icon: Badge(
                label: count,
                backgroundColor: color,
                offset: const Offset(9, -8),
                child: Icon(attentionIcon(worst), color: color)),
          ),
        );
      },
    );
  }
}

/// Opens the "Needs your attention" sheet.
Future<void> showAttentionSheet(BuildContext context, {AttentionService? service, AttentionActions actions = const AttentionActions()}) {
  final AttentionService svc = service ?? AttentionService.instance;
  return showDsSheet<void>(
    context,
    builder: (BuildContext sheet) => AttentionSheet(service: svc, actions: actions, host: context),
  );
}

/// The sheet: one card per item, worst first.
class AttentionSheet extends StatelessWidget {
  const AttentionSheet({super.key, required this.service, required this.actions, required this.host});
  final AttentionService service;
  final AttentionActions actions;

  /// The context that opened the sheet (screens are pushed from there after the sheet closes).
  final BuildContext host;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsSheetScaffold(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xs, AppSpace.lg, AppSpace.md),
        child: Semantics(
          header: true,
          child: Text('Needs your attention', style: AppType.title.copyWith(color: c.text)),
        ),
      ),
      child: ValueListenableBuilder<List<AttentionItem>>(
        valueListenable: service,
        builder: (BuildContext context, List<AttentionItem> items, _) {
          if (items.isEmpty) {
            return Padding(
              key: const Key('attention-empty'),
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.xxl),
              child: Text(
                'All good. Nothing needs your attention right now.',
                style: AppType.text.copyWith(color: c.textSecondary),
              ),
            );
          }
          return ListView.separated(
            shrinkWrap: true,
            padding: EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, DsSheetScaffold.bottomPadding(context)),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: AppSpace.md),
            itemBuilder: (BuildContext context, int i) =>
                AttentionCard(key: ValueKey<String>('attention-${items[i].id}'), item: items[i], service: service, actions: actions, host: host),
          );
        },
      ),
    );
  }
}

class AttentionCard extends StatefulWidget {
  const AttentionCard({super.key, required this.item, required this.service, required this.actions, required this.host});
  final AttentionItem item;
  final AttentionService service;
  final AttentionActions actions;
  final BuildContext host;

  @override
  State<AttentionCard> createState() => _AttentionCardState();
}

class _AttentionCardState extends State<AttentionCard> {
  bool _busy = false;
  bool _info = false;
  String? _error;

  Future<void> _run(Future<void> Function(AttentionContext) f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f(AttentionContext(sheet: context, host: widget.host, service: widget.service));
    } on AttentionFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'That did not work. Check the connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AttentionItem it = widget.item;
    final DsColors c = DsColors.of(context);
    final bool critical = it.severity == AttentionSeverity.critical;
    final bool large = largeText(context);
    final TextStyle detail = AppType.secondary.copyWith(height: 1.5, color: c.muted);
    // One lime button at most: the thing that is broken. The rest are choices.
    final Widget primary = DsPillButton(
      key: Key('attention-primary-${it.id}'),
      label: it.action,
      style: critical ? DsPillStyle.filled : DsPillStyle.tonal,
      height: 44,
      fontSize: 14,
      radius: AppRadius.button,
      padding: AppSpace.md,
      onPressed: _busy ? null : () => _run((AttentionContext x) => widget.actions.primary(x, it)),
    );
    final Widget? secondary = it.secondary == null
        ? null
        : DsPillButton.text(
            key: Key('attention-secondary-${it.id}'),
            label: it.secondary!,
            radius: AppRadius.button,
            padding: AppSpace.s10,
            color: c.muted,
            onPressed: _busy ? null : () => _run((AttentionContext x) => widget.actions.secondary(x, it)),
          );
    return Semantics(
      container: true,
      child: Material(
        color: c.isDark ? c.nav : c.nested,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: _attentionLine(c, it.severity)),
        ),
        child: Stack(
          children: <Widget>[
            Padding(
          padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    attentionIcon(it.severity),
                    size: 22,
                    color: attentionColor(context, it.severity),
                    semanticLabel: critical ? 'Problem' : 'Attention',
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Semantics(
                          header: true,
                          child: Text(it.title, style: AppType.body.copyWith(height: 1.35, color: c.text)),
                        ),
                        const SizedBox(height: AppSpace.xs),
                        Para(it.why, style: detail),
                      ],
                    ),
                  ),
                  if (it.info != null) ...<Widget>[
                    // The button lies over this corner; see the Positioned below.
                    const SizedBox(width: AppSpace.md + 34),
                  ],
                ],
              ),
              if (_info && it.info != null) ...<Widget>[
                const SizedBox(height: AppSpace.s10),
                Divider(height: 1, color: c.divider),
                const SizedBox(height: AppSpace.s10),
                Text(
                  it.info!,
                  key: Key('attention-info-text-${it.id}'),
                  style: detail.copyWith(color: c.textSecondary),
                ),
              ],
              if (_error != null) ...<Widget>[
                const SizedBox(height: AppSpace.s10),
                Semantics(
                  liveRegion: true,
                  child: Text(_error!, style: detail.copyWith(color: c.dangerLink)),
                ),
              ],
              const SizedBox(height: AppSpace.s10),
              if (secondary == null)
                primary
              else if (large)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[primary, const SizedBox(height: AppSpace.xs), secondary],
                )
              else
                Row(
                  children: <Widget>[
                    Expanded(child: primary),
                    const SizedBox(width: AppSpace.sm),
                    // A long second choice wraps instead of squeezing the first one away.
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 170), child: secondary),
                  ],
                ),
            ],
          ),
        ),
            if (it.info != null)
              PositionedDirectional(
                top: 3,
                end: 5,
                width: 48,
                height: 48,
                child: Center(child: DsIconButton(
                  key: Key('attention-info-${it.id}'),
                  plain: true,
                  icon: _info ? OrbIcons.chevronUpWide : OrbIcons.infoDotShort,
                  tooltip: _info ? 'Hide details' : 'More about this',
                  onPressed: () => setState(() => _info = !_info),
                )),
              ),
          ],
        ),
      ),
    );
  }
}

/// Where an action runs: the open sheet, and the screen that opened it.
class AttentionContext {
  const AttentionContext({required this.sheet, required this.host, required this.service});
  final BuildContext sheet;
  final BuildContext host;
  final AttentionService service;

  /// Closes the sheet and pushes [page] from the screen underneath.
  Future<void> open(Widget page) async {
    final NavigatorState nav = Navigator.of(host);
    if (sheet.mounted) Navigator.of(sheet).pop();
    await nav.push(MaterialPageRoute<void>(builder: (_) => page));
  }
}

/// A failure the card shows in plain words.
class AttentionFailure implements Exception {
  const AttentionFailure(this.message);
  final String message;
}

/// What the buttons do. [primary] / [secondary] are the dispatch (tested as is);
/// the effectful steps below are separate methods so tests can replace them.
class AttentionActions {
  const AttentionActions();

  Future<void> primary(AttentionContext c, AttentionItem it) async {
    switch (it.kind) {
      case AttentionKind.updateRequired:
      case AttentionKind.circleUpdate:
      case AttentionKind.updateAvailable:
        await showUpdateHelp(c);
      case AttentionKind.offline:
        await tryAgain();
      case AttentionKind.signedOut:
        if (c.sheet.mounted) Navigator.of(c.sheet).pop();
        signIn();
      case AttentionKind.keyUnreadable:
      case AttentionKind.keyWaiting:
        await openEncryptionKeys(c);
      case AttentionKind.keyAlarm:
        c.service.keyAlarmsOpened();
        await openEncryptionKeys(c);
      case AttentionKind.phoneProblem:
        await openDiagnostics(c);
      case AttentionKind.nobodySending:
        await openDelivery(c, it.circle!);
      case AttentionKind.serverChoice:
        if (await useServer(c, it.circle!)) await ServerChoiceStore.markAnswered(it.circle!.id);
      case AttentionKind.serverChoiceAgain:
        if (await useServer(c, it.circle!)) {
          await ServerChoiceStore.markAnswered(it.circle!.id);
          await ServerChoiceStore.markReofferAnswered(it.circle!.id, it.data! as String);
        }
      case AttentionKind.serverAdminSetup:
        if (await useServer(c, it.circle!)) await ServerChoiceStore.markAnswered(it.circle!.id);
      case AttentionKind.serverAutoApplied:
        await dismissAutoNotice(it.data! as String);
        c.service.autoNoticeDone(it.data! as String);
      case AttentionKind.serverJoin:
        try {
          await approveServerJoin();
        } catch (_) {
          throw const AttentionFailure('Could not approve the server. Check the connection and try again.');
        }
        c.service.serverJoinDone();
    }
  }

  Future<void> secondary(AttentionContext c, AttentionItem it) async {
    switch (it.kind) {
      case AttentionKind.updateAvailable:
        AppCompat.dismissed.value = true;
      case AttentionKind.serverChoice:
        await ServerChoiceStore.markAnswered(it.circle!.id);
      case AttentionKind.serverChoiceAgain:
        await ServerChoiceStore.markAnswered(it.circle!.id);
        await ServerChoiceStore.markReofferAnswered(it.circle!.id, it.data! as String);
      case AttentionKind.serverAdminSetup:
        ServerChoiceStore.snooze(it.circle!.id);
      case AttentionKind.serverAutoApplied:
        try {
          await keepOnPhone(it.data! as String);
        } catch (_) {
          throw const AttentionFailure('Could not switch to your phone. Check the connection and try again.');
        }
        c.service.autoNoticeDone(it.data! as String);
      case AttentionKind.nobodySending:
      case AttentionKind.serverJoin:
        c.service.snooze(it);
      default:
        break;
    }
  }

  // ---- effectful steps (tests override these) ----

  Future<void> showUpdateHelp(AttentionContext c) {
    final String host = ServerConfig.instance.apiBaseUrl;
    return showDsDialog<void>(
      c.sheet,
      builder: (BuildContext ctx) => DsDialog(
        title: 'Update Orbitly',
        message: 'Open the Play Store and update Orbitly. If you installed it from your server, download it again at '
            '${host.isEmpty ? 'your server' : host}/app.apk and install it. Your places, circles and keys stay.',
        actions: <Widget>[DsPillButton(label: 'OK', onPressed: () => Navigator.of(ctx).pop())],
      ),
    );
  }

  Future<void> tryAgain() async {
    await ServerReachability.instance.probeNow();
    unawaited(OfflineSync.flushAll());
  }

  void signIn() => ApiClient.onSessionExpired?.call();

  Future<void> openEncryptionKeys(AttentionContext c) => c.open(const EncryptionKeysScreen());

  Future<void> openDiagnostics(AttentionContext c) => c.open(const DiagnosticsScreen());

  Future<void> openDelivery(AttentionContext c, Circle circle) => c.open(DeliveryScreen(circle: circle));

  /// The existing add-server sheet (checks the server key, signs with this phone's key). True when done.
  Future<bool> useServer(AttentionContext c, Circle circle) async => await showAddServerSheet(c.sheet, circle: circle) == true;

  Future<void> dismissAutoNotice(String circleId) => PrivateRuntime.instance.lanesService.store.dismissAutoNotice(circleId);

  Future<void> keepOnPhone(String circleId) => keepAutoAppliedOnPhone(circleId);

  Future<void> approveServerJoin() => E2eeApp.service.approveServerJoin();
}
