import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../models/circle.dart';
import '../services/circle_service.dart';
import '../services/e2ee/e2ee_app.dart';
import 'delivery_screen.dart';
import '../services/e2ee/private_runtime.dart';
import '../services/e2ee/e2ee_models.dart';
import '../services/e2ee/e2ee_service.dart';
import '../services/e2ee/processing_controller.dart';
import '../services/server_config.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/circle_ds.dart';
import '../widgets/circle_widgets.dart';
import '../widgets/add_server_sheet.dart';
import '../widgets/private_circle_dialog.dart';
import '../widgets/processing_widgets.dart';
import '../widgets/trusted_server_prompt.dart';
import 'processing_screen.dart';
import 'encryption_keys_screen.dart';

/// Extension presets for an admin, label to hours.
const Map<String, int> kTempCircleExtensions = <String, int>{
  '1 day': 24,
  '3 days': 72,
  '1 week': 168,
};

/// One circle: my sharing switch, members (with role changes and removal for
/// admins), invite codes (admins), leave and delete.
class CircleDetailScreen extends StatefulWidget {
  const CircleDetailScreen({super.key, required this.circle, this.service, this.processing, this.e2ee});

  final Circle circle;
  final CircleService? service;

  /// Server processing of a Private circle (the "Require server processing" switch). Null: the app's own controller
  /// in the real app, nothing in tests and previews that pass a [service].
  final ProcessingController? processing;

  /// The circle's encryption state for tests and previews; the real app asks the server.
  @visibleForTesting
  final CircleE2eeState? e2ee;

  @override
  State<CircleDetailScreen> createState() => _CircleDetailScreenState();
}

class _CircleDetailScreenState extends State<CircleDetailScreen> {
  late Circle _circle = widget.circle;
  List<CircleMember> _members = <CircleMember>[];
  List<CircleInvite> _invites = <CircleInvite>[];
  String _myId = '';
  bool _loading = true;
  CircleException? _error;
  bool _sharingBusy = false;
  bool _busy = false;

  CircleService get _service => widget.service ?? CircleService.instance;

  // Private circle (end-to-end encryption, phase 1). Only loaded in the real
  // app (widget.service == null); tests and previews never touch it.
  E2eeService? get _e2ee => widget.service == null ? E2eeApp.service : null;
  ProcessingController? get _proc => widget.processing ?? (widget.service == null ? LanesProcessingController.instance : null);
  ProcessingSnapshot? _procSnap;
  bool _procBusy = false;

  /// The verified server processing state, for the owner's "Require server processing" switch. Silent on failure: the
  /// switch is simply not shown (the Server processing screen explains any problem).
  Future<void> _loadProcessing() async {
    final ProcessingController? c = _proc;
    if (c == null || !_circle.isAdmin || !_circle.isPrivate) return;
    try {
      final ProcessingSnapshot s = await c.load(_circle.id);
      if (mounted) setState(() => _procSnap = s);
    } catch (_) {}
  }

  Future<void> _setRequireServer(bool on) async {
    final ProcessingController? c = _proc;
    if (c == null || _procBusy) return;
    setState(() => _procBusy = true);
    try {
      await c.setRequireServer(_circle.id, on);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(on
                ? 'Server processing is now required. Every member\'s phone switches over by itself.'
                : 'Server processing is no longer required. Members can choose again.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(processingErrorText(e, step: 'The setting was not saved.').message)));
      }
    } finally {
      if (mounted) setState(() => _procBusy = false);
    }
    await _loadProcessing();
  }

  /// Owner/admin only, Private circles with an approved server key: the one switch.
  Widget? _requireServerRow() {
    final ProcessingSnapshot? s = _procSnap;
    if (s == null || !s.isPrivate || !s.iAmAdmin || s.legacy || !(s.hasServerKey || s.assistOn)) return null;
    return DsToggleRow(
      key: const Key('circle-require-server'),
      leading: circleTile(context, OrbIcons.shieldCheck),
      title: ProcessingCopy.requireSwitchTitle,
      subtitle: "Everyone's location goes to your server and members cannot turn it off.",
      value: s.required,
      onChanged: _procBusy ? null : _setRequireServer,
    );
  }

  late CircleE2eeState? _e2eeState = widget.e2ee;
  bool _e2eeBusy = false;

  Future<void> _loadE2ee() async {
    final E2eeService? svc = _e2ee;
    if (svc == null) return;
    try {
      final CircleE2eeState st = await svc.api.circleState(_circle.id);
      if (mounted) setState(() => _e2eeState = st);
    } catch (_) {
      // Older server without the endpoints: the toggle simply stays hidden.
    }
  }

  static const String _privateOnMessage =
      'From now on, in this circle: live positions, location history, places, arrival and departure '
              'events and the position in check-ins and SOS are encrypted on each phone. The server '
              'stores and forwards ciphertext only and cannot read where anyone is.\n\n'
              'Still visible to the server: who is in the circle, when phones are online and how often '
              'they upload. Chat in this circle is end-to-end encrypted too.\n\n'
              'Trips, driving reports and the weekly summary: members who keep their data on their phone get them '
              'calculated by their own phone (it may use more battery and data and can arrive late). The admin map, '
              'Dawarich export and place alerts made by the server only work for members who allow server processing; '
              'your phones work out arrivals and departures. SOS reaches your circle, but the server and any SMS contact '
              'cannot be told the position.\n\n'
              'Optional later: a circle admin can turn on server processing (Encryption keys > this circle > Server '
              'processing). Each member then decides for themselves whether the server may read their data; the server '
              'operator can read the data of members who allow it. Nobody can opt in another member.\n\n'
              'Existing places are re-encrypted and the server copies deleted. Location history the server '
              'already holds stays until each person deletes it in their settings. Every member needs the '
              'latest app and an approved phone. If every phone and the recovery phrase are lost, encrypted '
              'data cannot be recovered.';

  Future<void> _togglePrivate(bool on) async {
    // A private circle can never go back to normal mode (the server refuses it), so only turning on is offered.
    if (!on) return;
    final E2eeService? svc = _e2ee;
    if (svc == null || _e2eeBusy) return;
    // When the admin recommends trusting the server, offer the choice (trusted
    // preselected, strict one tap away). It is only a recommendation: no consent
    // is ever sent from here.
    bool recommended = false;
    if (on) {
      try {
        recommended = await svc.api.trustedServerDefault();
      } catch (_) {}
    }
    if (!mounted) return;
    PrivateModeChoice? choice;
    final bool ok = recommended
        ? ((choice = await showDialog<PrivateModeChoice>(
                context: context,
                builder: (BuildContext ctx) => PrivateModeChoiceDialog(message: _privateOnMessage))) !=
            null)
        : await PrivateCircleDialog.show(context);
    if (!ok || !mounted) return;
    setState(() => _e2eeBusy = true);
    try {
      if (on) {
        final LocalIdentity? id = await svc.identity();
        if (id == null) await svc.registerThisDevice(label: 'This phone');
        await svc.enableCircle(_circle.id);
        // Migration: seal this circle's existing places, then delete the server's plaintext copies.
        try {
          final int moved = await PrivateRuntime.instance.migratePlaces(_circle.id, primary: _circle.isPrimary);
          if (mounted && moved > 0) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text('$moved ${moved == 1 ? 'place was' : 'places were'} encrypted and removed from the server.')));
          }
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Private mode is on, but existing places could not be moved yet. Open Places and tap '
                    '"Share places with the circle" to retry.')));
          }
        }
      }
      await _loadE2ee();
      try {
        await PrivateRuntime.instance.setCircles(await _service.listCircles());
      } catch (_) {}
      if (on && choice == PrivateModeChoice.trusted && mounted) {
        // Lead the person to the processing screen, where each choice needs an explicit confirmation. Nothing is signed here.
        await Navigator.of(context).push<void>(MaterialPageRoute<void>(
            builder: (_) => ProcessingScreen(circle: _circle, service: svc)));
      } else if (on && mounted) {
        // Offer the one-tap sheet right after the circle becomes private; it explains itself
        // when the server is not set up. Nothing is signed unless the person taps OK.
        await showAddServerSheet(context, circle: _circle.copyWith(e2eeMode: 'private'));
      }
    } on NeedsCrossSignatureException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } catch (e) {
      final CircleException err = describeCircleError(e);
      if (mounted) {
        if (err.keyProblem != null) {
          setState(() => _e2eeBusy = false);
          await showPrivateKeyProblem(context, err);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err.message)));
        }
      }
    } finally {
      if (mounted) setState(() => _e2eeBusy = false);
    }
  }

  Widget _deliveryRow() => DsListRow(
        key: const Key('circle-why-cant-i-see'),
        leading: circleTile(context, OrbIcons.help),
        title: "Why can't I see everyone?",
        subtitle: 'See who is sending updates',
        chevron: true,
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DeliveryScreen(circle: _circle))),
      );

  Future<void> _addServer() async {
    await showAddServerSheet(context, circle: _circle);
    await _loadE2ee();
  }

  /// The Privacy card. Encryption and server rows are for admins; "Why can't I see everyone?"
  /// is for every member of a Private circle.
  List<Widget> _privacy() {
    final CircleE2eeState? st = _circle.isAdmin ? _e2eeState : null;
    final Widget? require = _requireServerRow();
    final List<Widget> rows = <Widget>[
      if (st != null) _privateRow(st),
      if (st != null && st.isPrivate) _serverRow(),
      if (require != null) require,
      if (_circle.isPrivate) _deliveryRow(),
    ];
    if (rows.isEmpty) return const <Widget>[];
    return <Widget>[
      ...circleSection('Privacy'),
      DsRowGroup(metrics: DsRowMetrics.roomy, children: rows),
    ];
  }

  Widget _privateRow(CircleE2eeState st) {
    if (!st.isPrivate) {
      return DsToggleRow(
        leading: circleTile(context, OrbIcons.lockOpen),
        title: 'Private circle',
        subtitle: 'Off: locations are not encrypted for the server',
        info: 'Turning it on encrypts locations so the server cannot read them. Some server features are not available in '
            'private circles.',
        value: false,
        onChanged: _e2eeBusy ? null : _togglePrivate,
      );
    }
    final DsColors c = DsColors.of(context);
    // A private circle can never go back to normal mode, so this is a fact and not a switch.
    return DsListRow(
      leading: circleTile(context, OrbIcons.lock),
      title: 'Private circle',
      subtitle: _circle.e2eeServerMember
          ? 'Old mode: the server can read this circle. This cannot be switched back to a normal circle.'
          : 'Locations are encrypted. ${_circle.serverAssist ? 'The server can read only the members who use it.' : 'Only members can read them.'} '
              'This cannot be switched back to a normal circle.',
      trailing: CircleRowInfo(
        title: 'Private circle',
        before: Text('On', style: AppType.label.copyWith(color: c.accentInk)),
        body: _circle.e2eeServerMember
            ? 'OLD TRUSTED-SERVER MODE: the Orbitly server can read this circle (every member allowed it). An admin can upgrade it under Encryption keys > Server processing.'
            : 'Positions, history, places and events are end-to-end encrypted: only the members can read them, '
                'except the data of members who use server processing, which the server can read too. '
                'Each member\'s own setting is under Encryption keys > Server processing. Chat is always end-to-end encrypted.\n\n'
                'A private circle cannot be switched back to normal mode. If you need a normal circle, create a new one.',
      ),
    );
  }

  Widget _serverRow() => DsListRow(
        key: const Key('circle-add-server'),
        leading: circleTile(context, OrbIcons.server),
        title: _circle.myLaneServer ? 'Server is processing' : 'Add server to this circle',
        subtitle: _circle.myLaneServer
            ? 'Your history, trips and driving reports are kept on the server. Tap to manage.'
            : 'Lets your own server keep your history, trips and driving reports for this circle. Takes three taps.',
        chevron: true,
        onTap: _addServer,
      );

  @override
  void initState() {
    super.initState();
    _load();
    _loadE2ee();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String me = await _service.myUserId();
      final List<CircleMember> members = await _service.listMembers(_circle.id);
      CircleMember? mine;
      for (final CircleMember m in members) {
        if (m.userId == me) mine = m;
      }
      final bool admin = mine?.isAdmin ?? _circle.isAdmin;
      final List<CircleInvite> invites =
          admin ? await _service.listInvites(_circle.id) : <CircleInvite>[];
      if (!mounted) return;
      setState(() {
        _myId = me;
        _members = members;
        _invites = invites;
        _circle = _circle.copyWith(
          role: admin ? 'admin' : 'member',
          memberCount: members.length,
          sharingEnabled: mine?.sharingEnabled ?? _circle.sharingEnabled,
        );
        _loading = false;
      });
      _loadProcessing(); // after the role is known: the switch is for admins only
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = describeCircleError(e);
        _loading = false;
      });
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Runs a mutation, reloads on success, shows the server's message on error.
  Future<bool> _run(Future<void> Function() action, {String? done}) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return true;
      setState(() => _busy = false);
      if (done != null) _snack(done);
      return true;
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _busy = false);
      _snack(describeCircleError(e).message);
      return false;
    }
  }

  Future<void> _toggleSharing(bool enabled) async {
    final Circle before = _circle;
    // Optimistic: the switch moves immediately; reverted if the server refuses.
    setState(() {
      _sharingBusy = true;
      _circle = _circle.copyWith(sharingEnabled: enabled);
      _members = <CircleMember>[
        for (final CircleMember m in _members)
          m.userId == _myId
              ? CircleMember(
                  userId: m.userId,
                  name: m.name,
                  role: m.role,
                  sharingEnabled: enabled)
              : m,
      ];
    });
    try {
      await _service.setSharing(_circle.id, enabled);
      if (!mounted) return;
      setState(() => _sharingBusy = false);
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sharingBusy = false;
        _circle = before;
      });
      _snack(describeCircleError(e).message);
      _load();
    }
  }

  Future<bool> _confirm(String title, String body, String action) =>
      showDsConfirm(
        context,
        title: title,
        message: body,
        confirmLabel: action,
        destructive: true,
      );

  Future<void> _remove(CircleMember m) async {
    if (!await _confirm(
        'Remove ${m.name}?',
        '${m.name} will no longer see this circle or share their location '
            'with it.',
        'Remove')) {
      return;
    }
    if (await _run(() => _service.removeMember(_circle.id, m.userId),
        done: '${m.name} was removed')) {
      _load();
    }
  }

  Future<void> _setRole(CircleMember m, String role) async {
    if (await _run(() => _service.setRole(_circle.id, m.userId, role),
        done: '${m.name} is now ${role == 'admin' ? 'an admin' : 'a member'}')) {
      _load();
    }
  }

  Future<void> _leave() async {
    if (!await _confirm(
        'Leave ${_circle.name}?',
        'You will stop sharing your location with this circle and need a '
            'new invite code to return.',
        'Leave')) {
      return;
    }
    if (await _run(() => _service.removeMember(_circle.id, 'me')) &&
        mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _delete() async {
    if (!await _confirm(
        'Delete ${_circle.name}?',
        'This permanently deletes the circle and removes all '
            '${_members.length} members. This cannot be undone.',
        'Delete circle')) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _service.deleteCircle(_circle.id);
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      final CircleException err = describeCircleError(e);
      if (!mounted) return;
      setState(() => _busy = false);
      if (err.status == 409) {
        // The server refuses when this is some member's only circle; show its
        // message and let the admin knowingly override.
        if (await _confirm('Some members have no other circle', err.message,
            'Delete anyway')) {
          if (await _run(() => _service.deleteCircle(_circle.id, force: true)) &&
              mounted) {
            Navigator.of(context).pop();
          }
        }
      } else {
        _snack(err.message);
      }
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _rename() async {
    String draft = _circle.name;
    String? icon = _circle.icon;
    final ({String name, String? icon})? edit = await showDsDialog<({String name, String? icon})>(
      context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setLocal) => DsDialog(
          title: 'Edit circle',
          titleStyle: AppType.heading,
          actionsInRow: true,
          actions: <Widget>[
            DsButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.of(ctx).pop()),
            DsButton(
              label: 'Save',
              height: 48,
              onPressed: () => Navigator.of(ctx).pop((name: draft.trim(), icon: icon)),
            ),
          ],
          children: <Widget>[
            DsTextField(
              label: 'Circle name',
              initialValue: _circle.name,
              autofocus: true,
              onChanged: (String v) => draft = v,
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const DsFieldLabel('Icon'),
                Wrap(
                  spacing: AppSpace.sm,
                  runSpacing: AppSpace.sm,
                  children: <Widget>[
                    for (final String e in kCircleIcons)
                      DsChoiceChip(
                        label: e,
                        semanticLabel: 'Icon $e',
                        height: 48,
                        selected: e == icon,
                        onTap: () => setLocal(() => icon = e),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (edit == null || edit.name.isEmpty || !mounted) return;
    final String? newName = edit.name == _circle.name ? null : edit.name;
    final String? newIcon = edit.icon == _circle.icon ? null : edit.icon;
    if (newName == null && newIcon == null) return;
    if (await _run(() => _service.updateCircle(_circle.id, name: newName, icon: newIcon)) && mounted) {
      setState(() => _circle = _circle.copyWith(name: newName, icon: newIcon));
    }
  }

  Future<void> _extend(int hours) async {
    Circle? updated;
    final bool ok = await _run(() async {
      updated = await _service.extendCircle(_circle.id, hours);
    }, done: 'Circle extended');
    if (ok && updated != null && mounted) {
      setState(() => _circle = _circle.copyWith(expiresAt: updated!.expiresAt));
    }
  }

  Future<void> _endNow() async {
    if (!await _confirm(
        'End ${_circle.name} now?',
        'Everyone stops seeing each other in this circle right away. '
            'This cannot be undone.',
        'End now')) {
      return;
    }
    if (await _run(() => _service.endCircle(_circle.id)) && mounted) {
      Navigator.of(context).pop();
    }
  }

  /// Admin sheet for a temporary circle: extend by a preset, or end it now.
  Future<void> _manageLifetime() async {
    final String ends = circleTimeLeftLabel(_circle.expiresAt!, DateTime.now().toUtc());
    final String? choice = await showDsSheet<String>(
      context,
      builder: (BuildContext ctx) => DsSheet(
        title: 'Temporary circle',
        children: <Widget>[
          CircleNote('${_circle.name} ${ends[0].toLowerCase()}${ends.substring(1)}.'),
          DsRowGroup(
            nested: true,
            metrics: DsRowMetrics.roomy,
            children: <Widget>[
              for (final MapEntry<String, int> p in kTempCircleExtensions.entries)
                DsListRow(
                  leading: circleTile(ctx, OrbIcons.clock),
                  title: 'Extend by ${p.key}',
                  onTap: () => Navigator.of(ctx).pop('extend:${p.value}'),
                ),
            ],
          ),
          DsRowGroup(
            danger: true,
            metrics: DsRowMetrics.roomy,
            children: <Widget>[
              DsListRow(
                leading: DsListRow.compactFor(ctx) ? null : const DsIconTile(OrbIcons.stopCircle, tone: DsTileTone.danger),
                title: 'End now',
                subtitle: 'Everyone stops seeing each other in this circle right away. This cannot be undone.',
                destructive: true,
                onTap: () => Navigator.of(ctx).pop('end'),
              ),
            ],
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'end') {
      await _endNow();
    } else {
      await _extend(int.parse(choice.substring(7)));
    }
  }

  Future<void> _newInvite() async {
    CircleInvite? created;
    final bool ok = await _run(() async {
      created = await _service.createInvite(_circle.id);
    }, done: 'Invite code created');
    if (ok && created != null && mounted) {
      setState(() => _invites = <CircleInvite>[created!, ..._invites]);
    }
  }

  Future<void> _revoke(CircleInvite inv) async {
    if (await _run(() => _service.revokeInvite(_circle.id, inv.id),
        done: 'Invite code revoked')) {
      if (mounted) {
        setState(() => _invites =
            _invites.where((CircleInvite i) => i.id != inv.id).toList());
      }
    }
  }

  Future<void> _share(CircleInvite inv) async {
    try {
      await Share.share(
        'Join my "${_circle.name}" circle on Orbitly!\n\n'
        '1. Install the Orbitly Android app\n'
        '2. Enter this server: ${ServerConfig.instance.apiBaseUrl}\n'
        '3. Use invite code ${inv.code}',
        subject: 'Join my Orbitly circle',
      );
    } catch (_) {
      if (mounted) _snack('Could not open the share sheet');
    }
  }

  Future<void> _copy(CircleInvite inv) async {
    await Clipboard.setData(ClipboardData(text: inv.code));
    if (mounted) _snack('Code copied to clipboard');
  }

  /// Make admin / make member, or remove: what the admin can do with [m].
  Future<void> _manage(CircleMember m) async {
    final String? choice = await showDsSheet<String>(
      context,
      builder: (BuildContext ctx) => DsSheet(
        title: m.name,
        children: <Widget>[
          CircleNote(dsMeta(<String>[m.isAdmin ? 'Admin' : 'Member', m.sharingEnabled ? 'Sharing' : 'Paused'])),
          DsRowGroup(
            nested: true,
            metrics: DsRowMetrics.roomy,
            children: <Widget>[
              DsListRow(
                leading: circleTile(ctx, OrbIcons.shieldCheck),
                title: m.isAdmin ? 'Make member' : 'Make admin',
                onTap: () => Navigator.of(ctx).pop(m.isAdmin ? 'member' : 'admin'),
              ),
            ],
          ),
          DsRowGroup(
            danger: true,
            metrics: DsRowMetrics.roomy,
            children: <Widget>[
              DsListRow(
                leading: DsListRow.compactFor(ctx) ? null : const DsIconTile(OrbIcons.trashWide, tone: DsTileTone.danger),
                title: 'Remove from circle',
                destructive: true,
                onTap: () => Navigator.of(ctx).pop('remove'),
              ),
            ],
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'remove') {
      await _remove(m);
    } else {
      await _setRole(m, choice);
    }
  }

  @override
  Widget build(BuildContext context) {
    final CircleException? err = _error;
    final Widget? state = _members.isNotEmpty
        ? null
        : _loading
            ? const DsSkeletonList(rows: 5)
            : err != null
                ? DsErrorState(
                    icon: err.offline ? OrbIcons.cloudOff : OrbIcons.errorCircle,
                    title: err.offline ? (err.title ?? 'No connection') : 'Couldn\'t load this circle',
                    message: err.message,
                    onRetry: _load,
                  )
                : null;
    final List<Widget> privacy = state == null ? _privacy() : const <Widget>[];
    return DsScreen(
      title: (_circle.icon != null ? '${_circle.icon} ' : '') + _circle.name,
      onRefresh: _load,
      pinActions: false,
      body: state,
      trailing: <Widget>[
        if (_circle.isAdmin)
          CircleSquareButton(
            icon: OrbIcons.pencil,
            tooltip: 'Edit circle name and icon',
            onPressed: _busy ? null : _rename,
          ),
      ],
      actions: <Widget>[
        DsButton.secondary(label: 'Leave circle', icon: OrbIcons.logout, height: 48, onPressed: _busy ? null : _leave),
        if (_circle.isAdmin)
          DsButton(
            label: 'Delete circle',
            icon: OrbIcons.trashWide,
            height: 48,
            style: DsPillStyle.softDanger,
            onPressed: _busy ? null : _delete,
          ),
      ],
      children: <Widget>[
        if (_circle.expiresAt != null) _lifetimeCard(),
        _sharingCard(),
        ...circleSection('Members (${_members.length})'),
        if (_members.isEmpty)
          const CircleNote('No members to show')
        else
          DsRowGroup(
            metrics: DsRowMetrics.roomy,
            children: <Widget>[for (final CircleMember m in _members) _memberRow(m)],
          ),
        if (_circle.isAdmin) ...<Widget>[
          ...circleSection(_invites.length > 1 ? 'Invite codes' : 'Invite code'),
          _inviteCard(),
        ],
        ...privacy,
        const DsGap(8),
      ],
    );
  }

  Widget _lifetimeCard() {
    final DsColors c = DsColors.of(context);
    final DateTime ends = _circle.expiresAt!;
    final DateTime now = DateTime.now().toUtc();
    return DsRowGroup(
      metrics: DsRowMetrics.roomy,
      children: <Widget>[
        DsListRow(
          leading: circleTile(context, OrbIcons.clock),
          title: 'Temporary circle',
          subtitle: circleTimeLeftLabel(ends, now),
          subtitleColor: ends.difference(now) < const Duration(days: 1) ? c.warningText : null,
          trailing: _circle.isAdmin
              ? DsButton.small(
                  padding: kCircleSmallPadding,
                  label: 'Change',
                  semanticLabel: 'Change when this circle ends',
                  onPressed: _busy ? null : _manageLifetime,
                )
              : null,
        ),
      ],
    );
  }

  Widget _sharingCard() {
    final bool on = _circle.sharingEnabled;
    return DsRowGroup(
      metrics: DsRowMetrics.roomy,
      children: <Widget>[
        DsToggleRow(
          leading: circleTile(context, on ? OrbIcons.pin : OrbIcons.pinOff, tone: on ? DsTileTone.accent : DsTileTone.neutral),
          title: 'Share my location',
          subtitle: on
              ? 'Everyone in this circle can see where you are.'
              : 'Paused: nobody in this circle can see where you are.',
          value: on,
          onChanged: _sharingBusy ? null : _toggleSharing,
        ),
      ],
    );
  }

  Widget _memberRow(CircleMember m) {
    final bool isMe = m.userId == _myId;
    return DsListRow(
      leading: CirclePersonAvatar(id: m.userId, name: m.name, you: isMe),
      title: isMe ? '${m.name} (you)' : m.name,
      subtitle: dsMeta(<String>[m.isAdmin ? 'Admin' : 'Member', m.sharingEnabled ? 'Sharing' : 'Paused']),
      semanticLabel: '${m.name}${isMe ? ', you' : ''}, ${m.isAdmin ? 'admin' : 'member'}, '
          'location ${m.sharingEnabled ? 'shared' : 'not shared'}',
      trailing: _circle.isAdmin && !isMe
          ? CircleSquareButton(icon: OrbIcons.more, tooltip: 'Manage ${m.name}', onPressed: _busy ? null : () => _manage(m))
          : null,
    );
  }

  Widget _inviteCard() {
    final DsColors c = DsColors.of(context);
    return DsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: dsSpaced(<Widget>[
          for (final CircleInvite inv in _invites)
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Semantics(
                        label: 'Invite code ${inv.code.split('').join(' ')}',
                        excludeSemantics: true,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(inv.code, style: AppType.title.copyWith(letterSpacing: 3, color: c.text)),
                        ),
                      ),
                      Text(
                        'Used ${inv.uses} of ${inv.maxUses}',
                        style: AppType.secondary.copyWith(height: 18 / 13, color: c.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                CircleSquareButton(icon: OrbIcons.copySquare, tooltip: 'Copy code', onPressed: () => _copy(inv)),
                const SizedBox(width: AppSpace.sm),
                CircleSquareButton(icon: OrbIcons.share, tooltip: 'Share code', onPressed: () => _share(inv)),
                const SizedBox(width: AppSpace.sm),
                CircleSquareButton(
                  icon: OrbIcons.trashWide,
                  tooltip: 'Revoke code',
                  color: c.dangerText,
                  onPressed: _busy ? null : () => _revoke(inv),
                ),
              ],
            ),
          if (_invites.isEmpty) const CircleNote('No active invite codes.'),
          DsButton(
            label: 'New invite code',
            icon: OrbIcons.personAddLow,
            height: 48,
            onPressed: _busy ? null : _newInvite,
          ),
          if ((_e2eeState?.isPrivate ?? false) && !_circle.myLaneServer)
            DsButton.secondary(
              key: const Key('invite-add-server'),
              label: 'Add server to this circle',
              icon: OrbIcons.server,
              height: 48,
              onPressed: _busy ? null : _addServer,
            ),
        ], AppSpace.s14),
      ),
    );
  }
}

/// This phone's own encryption key cannot be used, so a Private-circle action
/// that must be signed by it failed. Says why and leads to the repair instead of
/// a dead end.
Future<void> showPrivateKeyProblem(BuildContext context, CircleException err) async {
  final bool open = await showDsConfirm(
    context,
    title: "This phone's encryption key can't be used",
    message: '${err.message}\n\n'
        'In Encryption keys you can restore the key with your recovery phrase, link this phone from your other phone, '
        'or create new keys for this phone (the other members then see that your key changed).',
    confirmLabel: 'Open Encryption keys',
  );
  if (!open || !context.mounted) return;
  await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => const EncryptionKeysScreen()));
}
