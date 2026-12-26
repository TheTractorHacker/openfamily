import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/circle.dart';
import '../services/api_client.dart';
import '../services/e2ee/e2ee_app.dart';
import '../services/e2ee/e2ee_crypto.dart';
import '../services/e2ee/e2ee_models.dart';
import '../services/e2ee/e2ee_service.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import 'encryption_widgets.dart';
import 'security_widgets.dart';

/// Human wording for a device-member kind.
String viewerKindLabel(String? kind) => switch (kind) {
      'web' => 'Web viewer (browser)',
      'service' => 'Dawarich bridge (server process)',
      'server' => 'Orbitly server (can read the circle)',
      _ => 'Phone',
    };

/// The same in a list, where the long form does not fit.
String viewerKindShort(String? kind) => switch (kind) {
      'web' => 'Web viewer',
      'service' => 'Bridge',
      'server' => 'Orbitly server',
      _ => 'Phone',
    };

/// Shown before a web viewer gets the phone key of a circle with server processing (ADR 8.9).
const String kWebViewerLanesWarning =
    'This circle has server processing, so some members keep their data on their phone only. A web viewer that gets the circle key '
    'reads EVERYONE you can read, including those members. They did not agree to that. The other members of this circle will see that '
    'you have a web viewer. Share the key only if you accept that, and revoke the viewer when you no longer need it.';

const String kBridgeLanesNote =
    'In this circle a bridge gets only the server key (decided by the admin policy and each member\'s own choice), never the phone key.';

bool _isViewerKind(String k) => k == 'web' || k == 'service' || k == 'server';

/// Approves a read-only "device member" of the Private circles of this account:
/// a browser viewer or a Dawarich bridge. The viewer shows a request code; this
/// phone signs its key (same cross-signing as a second phone) and shows an
/// approval code to paste back. Codes are never stored or logged.
class ViewerApprovalScreen extends StatefulWidget {
  const ViewerApprovalScreen({super.key, required this.circle, this.service});
  final Circle circle;
  final E2eeService? service;

  @override
  State<ViewerApprovalScreen> createState() => _ViewerApprovalScreenState();
}

class _ViewerApprovalScreenState extends State<ViewerApprovalScreen> {
  E2eeService get _svc => widget.service ?? E2eeApp.service;
  final TextEditingController _codeIn = TextEditingController();
  LinkRequestInfo? _info;
  String? _approval;
  String? _message;
  String? _error;
  bool _busy = false;
  bool _loading = true;
  String _me = '';
  CircleE2eeState? _state;
  List<DeviceKey> _waiting = <DeviceKey>[];
  bool _lanes = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _codeIn.dispose();
    super.dispose();
  }

  String _msg(Object e) {
    if (e is E2eeFormatException) return e.message;
    if (e is E2eeAuthException) return 'The code is corrupted or forged.';
    if (e is FormatException) return 'This is not a valid request code. Paste the whole code.';
    if (e is StateError) return e.message;
    return errorText(e);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final LocalIdentity? id = await _svc.identity();
      final CircleE2eeState st = await _svc.api.circleState(widget.circle.id);
      List<DeviceKey> waiting = <DeviceKey>[];
      final bool lanes = st.isPrivate && await _svc.lanesOn(widget.circle.id);
      if (st.isPrivate && id != null) {
        try {
          await _svc.syncCircleKeys(widget.circle.id);
          // Wraps what is safe (own cross-signed keys) automatically.
          await _svc.processPending(widget.circle.id);
        } catch (_) {
          // Shown below as keys still waiting.
        }
        waiting = (await _svc.api.pending(widget.circle.id))
            .where((DeviceKey k) => k.userId == id.userId && _isViewerKind(k.kind) && k.isActive)
            .toList();
      }
      if (!mounted) return;
      setState(() {
        _state = st;
        _waiting = waiting;
        _lanes = lanes;
        _me = id?.userId ?? '';
        _loading = false;
      });
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _msg(e);
      });
    }
  }

  Future<void> _guard(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => _message = _msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
  }

  void _snack(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _inspect() => _guard(() async {
        final LinkRequestInfo i = await _svc.inspectViewerRequest(_codeIn.text);
        setState(() {
          _info = i;
          _approval = null;
        });
      });

  void _cancel() {
    setState(() {
      _info = null;
      _approval = null;
      _message = null;
      _codeIn.clear();
    });
  }

  Future<void> _approve() => _guard(() async {
        final String a = await _svc.approveLinkRequest(_info!);
        setState(() => _approval = a);
      });

  Future<void> _share(DeviceKey k) async {
    bool informed = false;
    if (_lanes && k.kind == 'web') {
      // ADR 8.9: in a circle with server processing a web viewer would read members who keep their data on their phone.
      informed = await showDsConfirm(context,
          title: 'Let this web viewer read the whole circle?',
          message: kWebViewerLanesWarning,
          confirmLabel: 'I understand: share the key',
          destructive: true);
      if (!informed) return;
    }
    await _guard(() async {
      await _svc.confirmWrap(widget.circle.id, k, viewerInformed: informed);
      _snack(informed ? 'Key shared. Other members can see that you have a web viewer here.' : 'Key shared');
      await _load();
    });
  }

  Future<void> _deny(DeviceKey k) async {
    // Waiting only means "no key for the current epoch". Unless it was never approved it may have read this circle
    // before, so it gets the full revocation (new key, honest words) and not "it never receives a circle key".
    if (k.approved != false) return _revoke(k);
    final bool ok = await showDsConfirm(context,
        title: 'Deny this ${viewerKindLabel(k.kind)}?',
        message: 'Its key is revoked on your account and it never receives a circle key.',
        confirmLabel: 'Deny',
        destructive: true);
    if (!ok) return;
    await _guard(() async {
      await _svc.revokeKey(k);
      _snack('Key denied');
      await _load();
    });
  }

  Future<void> _revoke(DeviceKey k) async {
    final bool admin = widget.circle.isAdmin;
    final bool ok = await showDsConfirm(context,
        title: 'Revoke "${_nameOf(k)}"?',
        message: 'This ${viewerKindLabel(k.kind)} stops receiving new data after a new key epoch. '
            'Data it already received stays readable by it. The key is revoked for all your Private circles. '
            '${admin ? 'As a circle admin you publish the new key now, so it cannot read what comes next.' : 'Only a circle admin can publish the new key; the server flags the circle (a new key is required) and an admin has to rotate it.'}',
        confirmLabel: 'Revoke',
        destructive: true);
    if (!ok) return;
    await _guard(() async {
      await _svc.revokeKey(k);
      if (admin) await _svc.bumpEpoch(widget.circle.id);
      _snack(admin ? 'Revoked, new key published' : 'Revoked. A circle admin must publish a new key');
      await _load();
    });
  }

  String _nameOf(DeviceKey k) => k.label.isNotEmpty ? k.label : viewerKindLabel(k.kind);

  String _when(DateTime t) {
    final DateTime l = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }

  /// After the code is copied: back to the lists, which then show the viewer when it still waits for a key.
  Future<void> _done() async {
    _cancel();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final LinkRequestInfo? info = _info;
    final bool failed = !_loading && _error != null;
    return PopScope(
      // Back from the comparison returns to the list, without approving anything.
      canPop: info == null,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (didPop || _busy || _info == null) return;
        _approval == null ? _cancel() : _done();
      },
      child: info != null && !_loading && !failed
          ? _inspected(info)
          : DsScreen(
              key: const ValueKey<String>('viewer-list'),
              title: 'Viewers and bridges',
              onRefresh: _loading || failed ? null : _load,
              body: failed ? LoadStateView(error: _error, offline: false, onRetry: _load) : null,
              children: _loading
                  ? const <Widget>[DsSkeletonList(rows: 4, avatar: false)]
                  : (failed ? const <Widget>[] : _page(_state!)),
            ),
    );
  }

  Widget? get _messageBox => _message == null
      ? null
      : Semantics(
          liveRegion: true,
          child: DsNotice(
            tone: DsNoticeTone.danger,
            lineHeight: 19 / 13,
            semanticPrefix: 'Error',
            child: Text(_message!, key: const Key('viewer-message')),
          ),
        );

  List<Widget> _page(CircleE2eeState st) {
    final List<DeviceKey> mineViewers = <DeviceKey>[];
    final List<(String, DeviceKey)> others = <(String, DeviceKey)>[];
    for (final CircleE2eeMember m in st.members) {
      for (final DeviceKey d in m.devices) {
        if (!_isViewerKind(d.kind) || !d.isActive) continue;
        if (m.userId == _me) {
          // One that never had a key is only in the list above, where it can be denied: it is not approved yet, or it
          // waits for the very first key of the circle. After a new key was made an approved one can wait too, and it
          // may hold older keys: it stays connected until it is revoked.
          final bool waits = _waiting.any((DeviceKey w) => w.deviceId == d.deviceId);
          final bool neverHadKey = waits && (d.approved == false || st.epoch <= 1);
          if (!neverHadKey) mineViewers.add(d);
        } else {
          others.add((m.name, d));
        }
      }
    }
    return <Widget>[
      const CircleNote(
        'Let a web viewer or a Dawarich bridge read circle data. Paste its request code, then compare digits. Approve only '
        'one you set up yourself.',
      ),
      if (!st.isPrivate)
        const DsNotice(
          icon: OrbIcons.info,
          lineHeight: 19 / 13,
          message: 'This circle is not a private circle, so there is no key to share.',
        ),
      CircleTextField(
        fieldKey: const Key('viewer-code'),
        label: 'Request code from the viewer or bridge',
        hint: 'Paste the whole code',
        controller: _codeIn,
      ),
      DsButton(label: 'Check this code', icon: OrbIcons.shieldCheck, height: 52, onPressed: _busy ? null : _inspect),
      if (_messageBox != null) _messageBox!,
      if (st.isPrivate) ..._lists(mineViewers, others),
    ];
  }

  Widget _inspected(LinkRequestInfo i) {
    final DsColors c = DsColors.of(context);
    final bool done = _approval != null;
    final String what = i.isServer ? 'server' : (i.kind == 'service' ? 'bridge' : 'viewer');
    final String warning = i.isServer
        ? 'This is the key of the Orbitly SERVER itself. Approving it only registers the key for your account. '
            'The server never receives the phone circle key, in any circle. It can read only what members who allowed '
            'server processing sealed for it (Server processing in each circle), and only after a circle admin turned that '
            'on.\nAnyone who controls the server host or its backups can read that data. Approve only a server you run yourself.'
        : (i.kind == 'service'
            ? 'A bridge (for example Dawarich) runs on a server. In circles with server processing it receives only the server '
                'key, so it can read members who allowed server processing and nobody else. In circles without server '
                'processing it reads nothing new.\nWhoever runs the server where the bridge runs can read that data. '
                'Approve only a bridge you set up yourself.\n'
                'The type (web viewer or bridge) is not part of the signed approval, so check it here.'
            : 'It can be given the key of your private circles, one circle at a time, each with its own warning. In a circle '
                'with server processing it then reads every member, including those who keep their data on their phone. The '
                'other members can see that you have a web viewer.\nWhoever controls the browser and its device can read that '
                'data. Approve only a viewer you set up yourself.\n'
                'The type (web viewer or bridge) is not part of the signed approval, so check it here.');
    return DsScreen(
      key: ValueKey<String>('viewer-check-$done'),
      title: done ? 'Copy the approval code' : 'Approve this $what?',
      actions: done
          ? <Widget>[
              DsButton(label: 'Copy approval', icon: OrbIcons.copySquare, height: 52, onPressed: () => _copy(_approval!)),
              DsButton.secondary(label: 'Done', height: 48, onPressed: _done),
            ]
          : <Widget>[
              DsBusyButton(
                label: 'It matches: approve',
                icon: OrbIcons.check,
                height: 52,
                busy: _busy,
                onPressed: _approve,
              ),
              DsButton.secondary(label: 'Cancel', height: 48, onPressed: _busy ? null : _cancel),
            ],
      children: <Widget>[
        DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
          DsListRow(
            key: const Key('viewer-name'),
            leading: circleTile(context, OrbIcons.devices),
            title: i.name == null || i.name!.isEmpty ? 'Unnamed device' : i.name!,
            subtitle: viewerKindLabel(i.kind),
            trailing: i.isServer ? null : const DsBadge('Read only'),
          ),
        ]),
        if (done) ...<Widget>[
          DsWell(
            radius: AppRadius.button,
            child: SelectableText(
              _approval!,
              key: const Key('viewer-approval'),
              style: AppType.mono.copyWith(fontSize: 12, height: 18 / 12, letterSpacing: 0, color: c.textSecondary),
            ),
          ),
          DsNotice(
            icon: OrbIcons.info,
            lineHeight: 19 / 13,
            title: 'Copy it into the $what now',
            message: 'It is shown only now and is not stored. After you paste it, the $what registers itself. Come back to '
                'this screen: if it still needs the circle key, it appears under "Waiting for a key" (this screen shares it '
                'automatically when it can).',
          ),
        ] else ...<Widget>[
          DigitBlock(digits: i.digits, label: 'Key digits \u00B7 ${i.short}'),
          Text(
            'Compare these digits with the ones the $what shows. Only approve if every group matches.',
            key: const Key('viewer-compare'),
            style: AppType.text.copyWith(fontWeight: FontWeight.w600, color: c.text),
          ),
          DsNotice(
            key: const Key('viewer-warning'),
            tone: DsNoticeTone.danger,
            icon: OrbIcons.warningPlain,
            lineHeight: 19 / 13,
            title: 'What this $what can read',
            child: Text(
              warning,
              key: Key(i.isServer
                  ? 'viewer-server-warning'
                  : (i.kind == 'service' ? 'viewer-bridge-warning' : 'viewer-web-warning')),
            ),
          ),
          DsNotice(
            icon: OrbIcons.info,
            lineHeight: 19 / 13,
            title: 'Next: an approval code',
            message: 'Copy it into the $what. It is shown only once and is not stored. If the $what still needs the circle '
                'key, it then appears under "Waiting for a key".',
          ),
        ],
        if (_messageBox != null) _messageBox!,
      ],
    );
  }

  List<Widget> _lists(List<DeviceKey> mine, List<(String, DeviceKey)> others) {
    final DsColors c = DsColors.of(context);
    Widget card(Key key, DeviceKey k, List<Widget> lines, List<Widget> buttons) => DsCard(
          key: key,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: dsSpaced(<Widget>[
              CircleCardTitle(_nameOf(k)),
              CircleNote('${viewerKindShort(k.kind)} \u00B7 key ${k.short}'),
              ...lines,
              const DsGap(AppSpace.sm),
              CircleButtonRow(children: buttons),
            ], AppSpace.xs),
          ),
        );
    return <Widget>[
      ...circleSection('Waiting for a key'),
      if (_waiting.isEmpty)
        const CircleNote('No viewer or bridge is waiting for the circle key.', key: Key('waiting-empty'))
      else
        for (final DeviceKey k in _waiting)
          card(
            Key('waiting-${k.deviceId}'),
            k,
            <Widget>[
              // In full, to compare with the viewer before it gets the circle key.
              SelectableText(
                k.fingerprint,
                key: Key('waiting-fingerprint-${k.deviceId}'),
                style: AppType.secondary.copyWith(fontFamily: 'monospace', color: c.textSecondary),
              ),
              if (k.approved == false) const CircleNote('Waiting for approval by a circle admin first.'),
              if (_lanes && k.kind == 'service') const CircleNote(kBridgeLanesNote, key: Key('bridge-lanes-note')),
              if (_lanes && k.kind == 'web')
                CircleNote(
                  'This circle has server processing. With the circle key this viewer reads everyone you can read, '
                  'including members who keep their data on their phone. They did not agree to that, and all members will '
                  'see that you have a web viewer. You confirm this before sharing.',
                  key: const Key('web-lanes-note'),
                  color: c.warningText,
                ),
              if (k.kind == 'server') const CircleNote('Use "Server processing" for this one.'),
            ],
            <Widget>[
              if (k.kind != 'server')
                DsButton.small(
                  padding: kCircleSmallPadding,
                  key: Key('share-${k.deviceId}'),
                  label: 'Share key',
                  onPressed: _busy || k.approved == false || (_lanes && k.kind == 'service') ? null : () => _share(k),
                ),
              DsButton.small(
                padding: kCircleSmallPadding,
                key: Key('deny-${k.deviceId}'),
                label: 'Deny',
                style: DsPillStyle.softDanger,
                onPressed: _busy ? null : () => _deny(k),
              ),
            ],
          ),
      ...circleSection('Connected to your account'),
      if (mine.isEmpty)
        const CircleNote('No viewer or bridge is connected to your account.', key: Key('connected-empty'))
      else
        for (final DeviceKey k in mine)
          card(
            Key('connected-${k.deviceId}'),
            k,
            <Widget>[
              CircleNote('Added ${_when(k.createdAt)}'),
              const CircleNote('After you revoke it, it gets no new data. What it already received stays readable.'),
            ],
            <Widget>[
              DsButton.small(
                padding: kCircleSmallPadding,
                key: Key('revoke-${k.deviceId}'),
                label: 'Revoke',
                style: DsPillStyle.softDanger,
                onPressed: _busy ? null : () => _revoke(k),
              ),
            ],
          ),
      if (others.isNotEmpty) ...<Widget>[
        ...circleSection("Other members' viewers"),
        DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
          for (final (String owner, DeviceKey k) in others)
            DsListRow(
              leading: circleTile(context, OrbIcons.devices),
              title: '$owner: ${_nameOf(k)}',
              subtitle: '${viewerKindShort(k.kind)} \u00B7 key ${k.short} \u00B7 added ${_when(k.createdAt)}',
            ),
        ]),
      ],
    ];
  }
}
