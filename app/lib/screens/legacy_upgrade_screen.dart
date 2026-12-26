import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../services/api_client.dart';
import '../services/e2ee/lanes_service.dart' show LanesNotReady;
import '../services/e2ee/processing_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import '../widgets/processing_widgets.dart';
import 'security_widgets.dart';

/// Admin action for a circle still in the old trusted-server mode: moves it to
/// per-member choice. Plain warnings first; the button stays off until the admin
/// ticks that they understood.
class LegacyUpgradeScreen extends StatefulWidget {
  const LegacyUpgradeScreen({super.key, required this.circle, this.controller});
  final Circle circle;
  final ProcessingController? controller;

  @override
  State<LegacyUpgradeScreen> createState() => _LegacyUpgradeScreenState();
}

class _LegacyUpgradeScreenState extends State<LegacyUpgradeScreen> {
  ProcessingController get _c => widget.controller ?? LanesProcessingController.instance;
  ProcessingSnapshot? _s;
  bool _loading = true;
  bool _busy = false;
  bool _understood = false;
  bool _done = false;
  String? _error;

  /// What failed, so the error state can name the cause (see describeError).
  Object? _errorCause;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _s == null;
      _error = null;
      _errorCause = null;
    });
    try {
      final ProcessingSnapshot s = await _c.load(widget.circle.id, force: true);
      if (!mounted) return;
      setState(() {
        _s = s;
        _loading = false;
      });
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = errorText(e);
        _errorCause = e;
      });
    }
  }

  void _say(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _upgrade() async {
    setState(() => _busy = true);
    try {
      await _c.upgradeLegacy(widget.circle.id);
      _done = true;
      _say('Circle upgraded');
    } on LanesNotReady catch (e) {
      _say('${e.names.join(', ')} must update the app first.');
    } catch (e) {
      _say(e is StateError ? e.message : errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  Future<void> _endLegacy() async {
    final bool ok = await showDsConfirm(context,
        title: ProcessingCopy.endLegacyTitle, message: ProcessingCopy.endLegacyBody, confirmLabel: 'End access', destructive: true);
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _c.endLegacyAccess(widget.circle.id);
      _say('The server can no longer open old data');
    } catch (e) {
      _say(errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ProcessingSnapshot? s = _s;
    if (_loading || s == null) {
      return DsScreen(
        title: 'Upgrade circle',
        backSize: 46,
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _errorCause != null
                ? LoadStateView.forError(_errorCause!, onRetry: _load)
                : LoadStateView(error: _error, offline: false, onRetry: _load),
      );
    }
    final bool canRun = s.legacy && s.notReady.isEmpty && s.hasServerKey && _understood && !_busy;
    return DsScreen(
      title: 'Upgrade circle',
      backSize: 46,
      topGap: 16,
      actions: <Widget>[
        if (s.iAmAdmin && s.legacy)
          DsButton(key: const Key('upgrade-run'), label: 'Upgrade circle', onPressed: canRun ? _upgrade : null),
      ],
      children: s.iAmAdmin
          ? _body(s)
          : const <Widget>[
              DsNotice(
                key: Key('upgrade-admin-only'),
                tone: DsNoticeTone.neutral,
                icon: OrbIcons.lock,
                message: 'Only a circle admin can upgrade this circle. Ask an admin to do it.',
              ),
            ],
    );
  }

  List<Widget> _body(ProcessingSnapshot s) {
    final DsColors c = DsColors.of(context);
    return <Widget>[
      DsTitle(widget.circle.name),
      if (!s.legacy)
        DsNotice(
          key: const Key('upgrade-not-legacy'),
          tone: DsNoticeTone.neutral,
          live: _done,
          showIcon: false,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(OrbIcons.checkW24, size: 20, color: c.accentInk),
              const SizedBox(width: AppSpace.s10),
              Expanded(
                child: Text(
                  _done
                      ? 'This circle now uses per-member choice. Nobody is opted in until they confirm on their own phone.'
                      : 'This circle is not in the old trusted-server mode.',
                  style: TextStyle(color: c.text),
                ),
              ),
            ],
          ),
        )
      else ...<Widget>[
        const DsNotice(
          key: Key('upgrade-warning'),
          tone: DsNoticeTone.warning,
          icon: OrbIcons.warningSlim,
          child: _UpgradeWarning(),
        ),
        if (s.notReady.isNotEmpty)
          DsNotice(
            key: const Key('upgrade-not-ready'),
            tone: DsNoticeTone.danger,
            message: s.notReady.map((String n) => '$n\'s app is out of date and cannot use this yet.').join(' '),
          ),
        if (!s.hasServerKey)
          const DsNotice(
            key: Key('upgrade-no-key'),
            tone: DsNoticeTone.danger,
            message: 'This server has no approved server key for this circle.',
          ),
        DsCard(
          // The row brings 2 dp more of its own than the mockup's.
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: 6),
          child: DsCheckRow(
            key: const Key('upgrade-understood'),
            label: 'I understand this cannot be undone and the server keeps what it has already read.',
            value: _understood,
            onChanged: _busy ? null : (bool v) => setState(() => _understood = v),
          ),
        ),
      ],
      if (!s.legacy && s.legacyAccessOpen) ...<Widget>[
        const DsSectionHeader('Old data', padding: EdgeInsets.only(top: AppSpace.md)),
        const DsParagraph(
          'This circle was upgraded from the old mode, and the server can still open data from before the upgrade. '
          'You can end that once it has processed what you need.',
        ),
        DsButton(
          key: const Key('upgrade-end-legacy'),
          label: 'End the server\'s access to old data',
          style: DsPillStyle.danger,
          height: 52,
          weight: FontWeight.w600,
          onPressed: _busy ? null : _endLegacy,
        ),
      ],
    ];
  }
}

/// [ProcessingCopy.upgradeBody] with its lines that start with "- " drawn as a list.
class _UpgradeWarning extends StatelessWidget {
  const _UpgradeWarning();

  @override
  Widget build(BuildContext context) {
    final TextStyle style = DefaultTextStyle.of(context).style;
    final List<String> lines =
        ProcessingCopy.upgradeBody.split('\n').where((String l) => l.isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < lines.length; i++) ...<Widget>[
          if (i > 0) SizedBox(height: lines[i].startsWith('- ') ? 8 : 10),
          if (lines[i].startsWith('- '))
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SizedBox(
                  width: 18,
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(start: 3),
                    child: ExcludeSemantics(child: Text('\u2022')),
                  ),
                ),
                Expanded(child: Para(lines[i].substring(2), style: style)),
              ],
            )
          else
            Para(lines[i], style: style),
        ],
      ],
    );
  }
}
