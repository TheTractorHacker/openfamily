import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../services/api_client.dart';
import '../services/e2ee/e2ee_crypto.dart';
import '../services/e2ee/lanes_service.dart' show LanesNotReady;
import '../services/e2ee/processing_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import '../widgets/add_server_sheet.dart';
import '../widgets/processing_widgets.dart';

/// Circle-wide processing settings. ONLY a circle admin can change them
/// (server-enforced and signed); everybody else sees the same screen read-only
/// with the reason. Nothing here can opt a member in.
class ProcessingPolicyScreen extends StatefulWidget {
  const ProcessingPolicyScreen({super.key, required this.circle, this.controller});
  final Circle circle;
  final ProcessingController? controller;

  @override
  State<ProcessingPolicyScreen> createState() => _ProcessingPolicyScreenState();
}

class _ProcessingPolicyScreenState extends State<ProcessingPolicyScreen> {
  ProcessingController get _c => widget.controller ?? LanesProcessingController.instance;
  ProcessingSnapshot? _s;
  bool _loading = true;
  bool _busy = false;
  ProcessingErrorText? _error;

  /// What failed, so the error state can name the cause (see describeError).

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _s == null;
      _error = null;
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
        _error = processingErrorText(e);
      });
    }
  }

  Future<void> _apply({required bool assist, required int defaultForNew, required int memberOptOut, required String done}) async {
    setState(() => _busy = true);
    try {
      await _c.setPolicy(widget.circle.id, assist: assist, defaultForNew: defaultForNew, memberOptOut: memberOptOut);
      _say(done);
    } on LanesNotReady catch (e) {
      _say('${e.names.join(', ')} must update the app first.');
    } catch (e) {
      _say(processingErrorText(e, step: 'The setting was not saved.').message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  void _say(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _toggleAssist(bool on) async {
    final ProcessingSnapshot s = _s!;
    final bool ok = await showDsConfirm(context,
        title: on ? ProcessingCopy.turnOnTitle : ProcessingCopy.turnOffTitle,
        message: on
            ? '${ProcessingCopy.turnOnBody}\n\nDefault for members: Server processing. You can change it to "Phone only" afterwards.'
            : ProcessingCopy.turnOffBody,
        confirmLabel: on ? 'Turn on' : 'Turn off',
        destructive: on);
    if (!ok) return;
    // Section 24: turning it on makes the server the default for members (their own phones sign it, with a
    // notice); turning it off keeps whatever default the admin had chosen.
    await _apply(
        assist: on,
        defaultForNew: on ? E2ee.lineServer : s.policy.defaultForNew,
        memberOptOut: E2ee.optOutAllowed,
        done: on
            ? 'Server processing is on. Each member\'s own phone switches it on for them, with a notice; anyone can opt out.'
            : 'Server processing is off');
  }

  Future<void> _setUpServerKey() async {
    await showAddServerSheet(context, circle: widget.circle, controller: _c);
    if (mounted) await _load();
  }

  Future<bool> _confirmRequired() async =>
      await showDsDialog<bool>(
        context,
        builder: (BuildContext ctx) => DsDialog(
          title: ProcessingCopy.requiredTitle,
          actionsGap: AppSpace.s10,
          actions: <Widget>[
            DsButton(
              label: 'Require it',
              style: DsPillStyle.danger,
              height: 52,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
            DsButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.of(ctx).pop(false)),
          ],
          children: <Widget>[
            Text(
              ProcessingCopy.requiredLead,
              style: AppType.text.copyWith(fontWeight: FontWeight.w600, color: DsColors.of(ctx).text),
            ),
            const DsBullets(ProcessingCopy.requiredPoints),
            const Padding(
              padding: EdgeInsets.only(bottom: AppSpace.xs),
              child: DsNotice(
                tone: DsNoticeTone.warning,
                icon: OrbIcons.warningPlain,
                lineHeight: 19 / 13,
                message: ProcessingCopy.operatorCanRead,
              ),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _setOptOut(int mode) async {
    final ProcessingSnapshot s = _s!;
    if (s.policy.memberOptOut == mode) return;
    if (mode == E2ee.optOutRequiredServer) {
      if (!await _confirmRequired()) return;
    }
    await _apply(assist: true, defaultForNew: s.policy.defaultForNew, memberOptOut: mode, done: 'Setting saved');
  }

  Future<void> _setDefault(int lane) async {
    final ProcessingSnapshot s = _s!;
    if (s.policy.defaultForNew == lane) return;
    await _apply(assist: true, defaultForNew: lane, memberOptOut: s.policy.memberOptOut, done: 'Default saved');
  }

  @override
  Widget build(BuildContext context) {
    final bool failed = !_loading && _error != null && _s == null;
    return DsScreen(
      title: 'Processing rules',
      body: failed ? DsErrorState(icon: _error!.icon, title: _error!.title, message: _error!.message, onRetry: _load) : null,
      children: _loading ? const <Widget>[DsSkeletonList(rows: 5)] : (failed ? const <Widget>[] : _page(_s!)),
    );
  }

  /// The long, plain explanation behind the "How this works" row. Same facts as before, in one place.
  static const String _howItWorks = 'Only a member\'s own phone signs where their data is processed. With "Server processing" as the default their phone '
      'does it for them, shows it, and they can switch it off at any time (unless the server\'s administrator has turned '
      'automatic switching off; then members are asked). When server processing is required, every member\'s phone '
      'signs it by itself and members cannot switch it off.';

  List<Widget> _page(ProcessingSnapshot s) {
    final bool admin = s.iAmAdmin;
    final bool canEdit = admin && !_busy && s.isPrivate && !s.legacy && !s.unconfirmed;
    String? blocked;
    if (s.unconfirmed) {
      blocked = 'The current settings could not be confirmed right now, so they cannot be changed. Pull down on the previous screen to try again.';
    } else if (!s.isPrivate) {
      blocked = 'This is not a private circle.';
    } else if (s.legacy) {
      blocked = 'This circle is in the old trusted-server mode. Upgrade it first (Server processing > Upgrade this circle).';
    } else if (!s.assistOn && s.notReady.isNotEmpty) {
      blocked = s.notReady.map((String n) => '$n\'s app is out of date and cannot use this yet.').join(' ');
    } else if (!s.assistOn && !s.hasServerKey) {
      blocked = 'This Orbitly server has no approved server key for this circle yet. Tap "Set up the server key" below: if you run this server you can finish it from here.';
    }
    final bool canTurnOn = canEdit && (s.assistOn || blocked == null);
    return <Widget>[
      if (!admin) const ProcessingNote(noteKey: Key('policy-readonly'), icon: OrbIcons.info, text: ProcessingCopy.adminOnly),
      DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
        DsToggleRow(
          key: const Key('policy-assist-switch'),
          leading: circleTile(context, OrbIcons.server, tone: s.assistOn ? DsTileTone.accent : DsTileTone.neutral),
          title: 'Server processing for ${widget.circle.name}',
          subtitle: s.assistOn
              ? 'On. The server can read the data of members who allow it.'
              : 'Off. Every member\'s phone does the processing and nothing is readable by the server.',
          value: s.assistOn,
          onChanged: canTurnOn ? _toggleAssist : null,
        ),
      ]),
      const CircleNote(ProcessingCopy.operatorCanRead),
      if (admin && blocked != null)
        ProcessingNote(noteKey: const Key('policy-blocked'), icon: OrbIcons.warningPlain, color: AppColors.statusOrange, text: blocked),
      if (admin && !s.assistOn && s.isPrivate && !s.legacy && s.notReady.isEmpty && !s.hasServerKey)
        DsButton(
          key: const Key('policy-setup-server'),
          label: 'Set up the server key',
          icon: OrbIcons.key,
          height: 52,
          onPressed: _busy ? null : _setUpServerKey,
        ),
      if (s.assistOn) ...<Widget>[
        ...circleSection('Can members keep their data on their phone?'),
        DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
          DsRadioRow(
            key: const Key('opt-allowed'),
            title: 'Yes, members can opt out',
            subtitle: 'Default. Each member decides in their own settings.',
            selected: s.policy.memberOptOut == E2ee.optOutAllowed,
            onTap: canEdit ? () => _setOptOut(E2ee.optOutAllowed) : null,
          ),
          DsRadioRow(
            key: const Key('opt-required'),
            title: 'No, server processing is required',
            subtitle: 'Everyone\'s phone sends its location to your server and members cannot turn it off. Applies to child '
                'accounts too. A phone that has not switched over yet cannot send positions until it has.',
            selected: s.policy.memberOptOut == E2ee.optOutRequiredServer,
            onTap: canEdit ? () => _setOptOut(E2ee.optOutRequiredServer) : null,
          ),
        ]),
        ...circleSection('What does a member start with?'),
        DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
          DsRadioRow(
            key: const Key('default-server'),
            title: 'Server processing',
            subtitle: 'Recommended. Their phone switches it on and shows a notice.',
            selected: s.policy.defaultForNew == E2ee.lineServer,
            onTap: canEdit ? () => _setDefault(E2ee.lineServer) : null,
          ),
          DsRadioRow(
            key: const Key('default-phone'),
            title: 'Phone only',
            subtitle: 'Members are asked first. Nothing reaches the server until they confirm it themselves.',
            selected: s.policy.defaultForNew == E2ee.linePhone,
            onTap: canEdit ? () => _setDefault(E2ee.linePhone) : null,
          ),
        ]),
        DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
          DsListRow(
            key: const Key('policy-how'),
            leading: circleTile(context, OrbIcons.help),
            title: 'How this works',
            chevron: true,
            onTap: () => showInfoSheet(context, title: 'How this works', body: _howItWorks),
          ),
        ]),
      ],
      const CircleNote('Only a circle admin can change these settings. Every change is signed and visible to all members.'),
    ];
  }
}
