import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../screens/security_widgets.dart' show errorText;
import '../services/e2ee/add_server_flow.dart';
import '../services/e2ee/e2ee_crypto.dart';
import '../services/e2ee/lanes_service.dart' show LanesNotReady;
import '../services/e2ee/processing_controller.dart';
import '../theme/app_theme.dart';
import '../services/server_config.dart';
import 'ds/ds.dart';
import 'onboarding_ui.dart';
import 'server_prompts.dart' show updateMessageText;

/// "Add server to this circle": one guided sheet, three steps (add, check the
/// code, OK). Logic lives in [AddServerFlow]; this file is text and layout.
/// Resolves to true when the server was added or removed.
Future<bool?> showAddServerSheet(BuildContext context, {required Circle circle, ProcessingController? controller}) {
  return showDsSheet<bool>(
    context,
    builder: (BuildContext ctx) => AddServerSheet(circle: circle, controller: controller),
  );
}

class AddServerSheet extends StatefulWidget {
  const AddServerSheet({super.key, required this.circle, this.controller});
  final Circle circle;
  final ProcessingController? controller;

  @override
  State<AddServerSheet> createState() => _AddServerSheetState();
}

class _AddServerSheetState extends State<AddServerSheet> {
  late final AddServerFlow _flow = AddServerFlow(widget.controller ?? LanesProcessingController.instance);
  AddServerPlan? _plan;
  Object? _loadError;
  bool _loading = true;
  bool _busy = false;
  int _step = 1;
  bool _mismatch = false;
  bool _fullCode = false;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final AddServerPlan p = await _flow.plan(widget.circle.id);
      if (!mounted) return;
      setState(() {
        _plan = p;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e;
        _loading = false;
      });
    }
  }

  Future<void> _ok() async {
    final AddServerPlan? p = _plan;
    if (p == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _flow.confirm(widget.circle.id, p);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _done = true;
      });
    } on LanesNotReady catch (e) {
      _fail('Some people need to update the Orbitly app first: ${e.names.join(', ')}. Ask them, then try again.');
    } on StateError catch (e) {
      _fail(e.message);
    } catch (e) {
      _fail(errorText(e));
    }
  }

  void _fail(String m) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = m;
    });
  }

  Future<void> _remove() async {
    bool del = true;
    final bool? ok = await showDsDialog<bool>(
      context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter set) => DsDialog(
          title: 'Remove the server?',
          message:
              'Your location will be shared privately, encrypted from phone to phone. The server will no longer keep your history, trips or driving reports; you get no reports unless you turn on phone reports (uses more battery).',
          actions: <Widget>[
            DsButton(key: const Key('add-server-remove-confirm'), label: 'Remove server', style: DsPillStyle.danger, onPressed: () => Navigator.of(ctx).pop(true)),
            DsButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(ctx).pop(false)),
          ],
          children: <Widget>[
            DsCheckRow(
              key: const Key('add-server-remove-delete'),
              label: 'Also delete the copies the server already holds of my data',
              value: del,
              onChanged: (bool v) => set(() => del = v),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _flow.remove(widget.circle.id, deleteCopies: del);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _fail(e is StateError ? e.message : errorText(e));
    }
  }

  Future<void> _removeEveryone() async {
    final bool? ok = await showDsDialog<bool>(
      context,
      builder: (BuildContext ctx) => DsDialog(
        title: 'Remove the server for everyone?',
        message: 'Server processing is switched off for the whole circle and the server deletes the data it holds for this circle. Phones keep what they already have.',
        actions: <Widget>[
          DsButton(key: const Key('add-server-remove-all-confirm'), label: 'Remove for everyone', style: DsPillStyle.danger, onPressed: () => Navigator.of(ctx).pop(true)),
          DsButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(ctx).pop(false)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final ProcessingSnapshot s = _plan!.snapshot;
    setState(() => _busy = true);
    try {
      await _flow.removeForEveryone(widget.circle.id, defaultForNew: s.policy.defaultForNew, memberOptOut: E2ee.optOutAllowed);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _fail(e is StateError ? e.message : errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) => DsSheet(
        key: const Key('add-server-sheet'),
        gap: AppSpace.s14,
        // 14 under the handle, which brings 12 of its own.
        children: <Widget>[const DsGap(AppSpace.xxs), ..._content()],
      );

  Widget _title(String t) => DsTitle(t);

  Widget _stepLine(int n) => Text(
        'Step $n of 3',
        style: AppType.helper.copyWith(height: AppType.normalLine, fontWeight: FontWeight.w600, color: DsColors.of(context).muted),
      );

  Widget _p(String t, {Key? key}) => DsParagraph(t, key: key);

  Widget _alert(String t, {Key? key}) => DsNotice(key: key, tone: DsNoticeTone.danger, message: t, live: true);

  Widget _close([String label = 'Close']) =>
      DsButton.text(key: const Key('add-server-close'), label: label, onPressed: () => Navigator.of(context).pop(false));

  Widget _retry() => DsButton(key: const Key('add-server-retry'), label: 'Check again', onPressed: _load);

  List<Widget> _content() {
    if (_loading) return const <Widget>[Padding(padding: EdgeInsets.all(AppSpace.xxl), child: Center(child: CircularProgressIndicator()))];
    if (_loadError != null) {
      return <Widget>[
        _title('Add server to this circle'),
        _p('This server does not support adding a server from the app yet, or it could not be reached. Update the server and the app, or try again later.', key: const Key('add-server-unavailable')),
        _close(),
      ];
    }
    final AddServerPlan p = _plan!;
    final DsColors c = DsColors.of(context);
    switch (p.state) {
      case AddServerState.notPrivate:
        return <Widget>[
          _title('Add server to this circle'),
          _p('This is a normal circle, so the server already keeps its positions. Nothing to add.', key: const Key('add-server-normal')),
          _close(),
        ];
      case AddServerState.legacy:
        return <Widget>[
          _title('Add server to this circle'),
          _p('This circle uses the older "trusted server" mode. Open Encryption keys for this circle to upgrade it first.', key: const Key('add-server-legacy')),
          _close(),
        ];
      case AddServerState.serverMissing:
        return <Widget>[
          _title('The server is not ready yet'),
          _p(p.profile.device == null
              ? 'The server makes its own key and asks you to approve it. That can take about a minute, for example after keys were reset. Tap "Check again". If it stays like this, open the admin page (Settings > Server setup) or docs /docs/server-setup.'
              : 'The server has a key, but this circle does not accept it yet. Ask the person who runs the server to finish the steps in docs /docs/server-setup, then try again.',
              key: const Key('add-server-notenrolled')),
          _retry(),
          _close(),
        ];
      case AddServerState.keyConflict:
        return <Widget>[
          _title('Stop: the server key does not add up'),
          _alert('The server gave two different answers about its own key. Do not continue. Check that this app points to your own server (Settings > Server), and ask the person who runs it.',
              key: const Key('add-server-conflict')),
          _close(),
        ];
      case AddServerState.needsAdmin:
        return <Widget>[
          _title('Ask the circle admin'),
          _p('Only a circle admin can turn the server on for a circle. Ask them to tap "Add server to this circle". After that you will be asked here, and you decide for your own location.', key: const Key('add-server-needs-admin')),
          _close(),
        ];
      case AddServerState.membersNeedUpdate:
        return <Widget>[
          _title('Some people need to update the app'),
          _p('Before the server can be added, these people need the newest Orbitly app: ${p.names.join(', ')}.', key: const Key('add-server-update')),
          _p('Message to send them:'),
          DsWell(
            child: SelectableText(
              updateMessageText(ServerConfig.instance.apiBaseUrl),
              key: const Key('add-server-update-message'),
              style: AppType.secondary.copyWith(height: 1.5, color: c.text),
            ),
          ),
          _close(),
        ];
      case AddServerState.alreadyAdded:
        return <Widget>[
          _title('Server added'),
          _p('The server already works with your location in this circle.', key: const Key('add-server-added')),
          if (_error != null) _alert(_error!),
          DsButton(key: const Key('add-server-remove'), label: 'Remove server', style: DsPillStyle.dangerOutline, onPressed: _busy ? null : _remove),
          if (p.snapshot.iAmAdmin) ...<Widget>[
            const DsGap(AppSpace.s10),
            DsButton(key: const Key('add-server-remove-all'), label: 'Remove server for everyone', style: DsPillStyle.softDanger, onPressed: _busy ? null : _removeEveryone),
          ],
          _close(),
        ];
      case AddServerState.serverWaiting:
        return <Widget>[
          _title('Your server wants to join'),
          _p('The server is asking to join and a server administrator has to approve it on their phone (Settings > Server setup, or any circle > Add server). Ask them, then check again.',
              key: const Key('add-server-waiting')),
          _retry(),
          _close(),
        ];
      case AddServerState.approveServer:
      case AddServerState.ready:
        break;
    }
    if (_done) {
      return <Widget>[
        _title('Server added'),
        _p(p.adminTurnsOn
            ? 'The server is on for this circle and for you. Everyone else\'s own phone switches it on for them the next time they open the app and shows them a notice; each can switch it off. You cannot switch anyone on yourself.'
            : 'The server now works with your location in this circle.', key: const Key('add-server-success')),
        DsButton(key: const Key('add-server-finish'), label: 'Done', onPressed: () => Navigator.of(context).pop(true)),
      ];
    }
    if (_mismatch) {
      return <Widget>[
        _title('Stop: the codes are different'),
        _alert('Do not continue. Nothing was changed. The server you are connected to may not be your own, or its key was replaced. Check the server address in the app (Settings > Server), then compare again with the admin page of your own server. If they still differ, ask whoever runs the server to set up the key again.',
            key: const Key('add-server-mismatch')),
        DsButton.secondary(key: const Key('add-server-compare-again'), label: 'Compare again', onPressed: () => setState(() => _mismatch = false)),
        _close(),
      ];
    }
    switch (_step) {
      case 1:
        return <Widget>[
          _stepLine(1),
          _title(p.state == AddServerState.approveServer ? 'Your server wants to join' : 'Use the server (recommended)'),
          if (p.state == AddServerState.approveServer) _p('This server is asking to join your circle as its own device, so it can keep maps, history and driving reports for people who choose it. Only you can approve it, and only after you compare its code.', key: const Key('add-server-join-intro')),
          DsNotice(key: const Key('add-server-explain'), icon: OrbIcons.server, message: addServerExplanation(p.profile)),
          DsButton(key: const Key('add-server-next'), label: 'Next', onPressed: () => setState(() => _step = 2)),
          _close('Not now'),
        ];
      case 2:
        return <Widget>[
          _stepLine(2),
          _title('Check the code'),
          _p('Open the admin page of your server on a computer (Settings > Server setup). It shows four groups like these, and a QR code. Are they the same?'),
          _CodeGrid(p.words.split(' '), key: const Key('add-server-code-words')),
          DsButton.text(key: const Key('add-server-full'), label: _fullCode ? 'Hide the full code' : 'Show the full code', onPressed: () => setState(() => _fullCode = !_fullCode)),
          if (_fullCode)
            DsWell(child: Text(p.digits, key: const Key('add-server-digits'), style: AppType.mono.copyWith(color: c.text))),
          DsButton(key: const Key('add-server-same'), label: 'Yes, they are the same', onPressed: () => setState(() => _step = 3)),
          DsButton(key: const Key('add-server-different'), label: 'No, they are different', style: DsPillStyle.softDanger, onPressed: () => setState(() => _mismatch = true)),
        ];
      default:
        return <Widget>[
          _stepLine(3),
          _title(p.adminTurnsOn ? 'Turn the server on' : 'Use the server'),
          _p(p.adminTurnsOn
              ? 'Tapping OK ${p.state == AddServerState.approveServer ? 'approves the server and ' : ''}turns the server on for this circle and for you. Other members are on the server by default: their own phones switch it on, with a notice, and each can switch it off.'
              : 'Tapping OK lets the server work with your location in this circle. You can remove it again at any time.', key: const Key('add-server-confirm-text')),
          if (_error != null) _alert(_error!, key: const Key('add-server-error')),
          DsBusyButton(key: const Key('add-server-ok'), label: 'OK', busy: _busy, onPressed: _ok),
          _close('Cancel'),
        ];
    }
  }
}

/// The groups of the short code, two in a row, large enough to compare across a room.
class _CodeGrid extends StatelessWidget {
  const _CodeGrid(this.groups, {super.key});

  final List<String> groups;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    Widget cell(String g) => Container(
          constraints: const BoxConstraints(minHeight: 66),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.sm),
          decoration: BoxDecoration(
            color: c.raised,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: Border.all(color: c.borderStrong),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              g,
              style: AppType.rootTitle.copyWith(
                color: c.text,
                letterSpacing: 2,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        );
    return Column(
      children: <Widget>[
        for (int i = 0; i < groups.length; i += 2) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpace.sm),
          Row(
            children: <Widget>[
              Expanded(child: cell(groups[i])),
              const SizedBox(width: AppSpace.sm),
              Expanded(child: i + 1 < groups.length ? cell(groups[i + 1]) : const SizedBox.shrink()),
            ],
          ),
        ],
      ],
    );
  }
}
