import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../services/api_client.dart';
import '../services/e2ee/e2ee_app.dart';
import '../services/e2ee/e2ee_models.dart';
import '../services/e2ee/e2ee_service.dart';
import '../services/e2ee/e2ee_trust.dart';
import '../services/e2ee/lanes_store.dart' show LaneStatus;
import '../services/e2ee/private_runtime.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import '../widgets/trusted_server_prompt.dart';
import 'encryption_widgets.dart';
import 'member_safety_screen.dart';
import 'security_widgets.dart';
import 'circle_detail_screen.dart';
import 'processing_screen.dart';
import 'viewer_approval_screen.dart';

/// Asks for the password (and a 2FA code if the person uses one) before an
/// owner-approval action. Null when cancelled.
Future<({String password, String totp})?> askOwnerStepUp(BuildContext context,
        {required String title, required String message, required String confirmLabel}) =>
    showDsDialog<({String password, String totp})>(
      context,
      builder: (_) => _OwnerStepUpDialog(title: title, message: message, confirmLabel: confirmLabel),
    );

class _OwnerStepUpDialog extends StatefulWidget {
  const _OwnerStepUpDialog({required this.title, required this.message, required this.confirmLabel});
  final String title;
  final String message;
  final String confirmLabel;

  @override
  State<_OwnerStepUpDialog> createState() => _OwnerStepUpDialogState();
}

class _OwnerStepUpDialogState extends State<_OwnerStepUpDialog> {
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _code = TextEditingController();

  @override
  void dispose() {
    _pw.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DsDialog(
      title: widget.title,
      message: widget.message,
      actionsGap: AppSpace.s10,
      actions: <Widget>[
        DsButton(
          label: widget.confirmLabel,
          height: 52,
          onPressed: () {
            if (_pw.text.isEmpty) return;
            Navigator.of(context).pop((password: _pw.text, totp: _code.text.trim()));
          },
        ),
        DsButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.of(context).pop()),
      ],
      children: <Widget>[
        DsTextField(
          fieldKey: const Key('owner-stepup-password'),
          controller: _pw,
          label: 'Your password',
          obscure: true,
          autofocus: true,
        ),
        DsTextField(
          fieldKey: const Key('owner-stepup-totp'),
          controller: _code,
          label: 'Two-factor code (only if you use one)',
          keyboardType: TextInputType.number,
        ),
      ],
    );
  }
}

/// One circle's encryption: status, new-key duty, requests from new/replacement
/// keys ("Waiting for approval"), and every member's verification state.
/// This phone's VERIFIED lane facts for one circle (null when unknown): what the "Server processing" row says.
typedef LaneFactsReader = Future<({LaneStatus status, bool assist})?> Function(String circleId);

Future<({LaneStatus status, bool assist})?> _storedLaneFacts(String circleId) async {
  final PrivateRuntime? rt = PrivateRuntime.existing; // never creates a runtime (tests, signed out)
  if (rt == null) return null;
  return (status: await rt.lanesService.store.status(circleId), assist: (await rt.lanesService.store.policy(circleId)).assist);
}

/// The real state for the "Server processing" row, from the lane facts this phone verified.
String processingRowSubtitle({required bool legacy, ({LaneStatus status, bool assist})? facts}) {
  if (legacy) return 'Old mode: the server can read it';
  if (facts == null) return 'See where your data is processed';
  switch (facts.status) {
    case LaneStatus.serverAssisted:
      return 'On for you';
    case LaneStatus.serverPending:
      return 'Switching on for you';
    case LaneStatus.verificationFailed:
      return 'Phone only (could not be confirmed)';
    case LaneStatus.phoneOnly:
      return facts.assist ? 'Phone only for you (you can switch it on)' : 'Phone only (off for this circle)';
  }
}

class EncryptionCircleScreen extends StatefulWidget {
  const EncryptionCircleScreen(
      {super.key, required this.circle, this.service, this.promptStore = const TrustedServerPromptStore(), this.laneFacts = _storedLaneFacts});
  final Circle circle;
  final E2eeService? service;
  final TrustedServerPromptStore promptStore;
  final LaneFactsReader laneFacts;

  @override
  State<EncryptionCircleScreen> createState() => _EncryptionCircleScreenState();
}

class _EncryptionCircleScreenState extends State<EncryptionCircleScreen> {
  E2eeService get _svc => widget.service ?? E2eeApp.service;
  CircleE2eeState? _state;
  PendingReport _pending = const PendingReport();
  Map<String, TrustAssessment> _trust = <String, TrustAssessment>{};
  String _me = '';
  List<E2eeAlarm> _laneAlarms = <E2eeAlarm>[];
  ({LaneStatus status, bool assist})? _laneFacts;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  /// What failed, so the error state can name the cause (see describeError).
  Object? _errorCause;
  bool _showTrustPrompt = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _errorCause = null;
    });
    try {
      final LocalIdentity? id = await _svc.identity();
      final CircleE2eeState st = await _svc.api.circleState(widget.circle.id);
      PendingReport p = const PendingReport();
      if (st.isPrivate && id != null) {
        await _svc.syncCircleKeys(widget.circle.id);
        p = await _svc.processPending(widget.circle.id);
      }
      final Map<String, TrustAssessment> t = <String, TrustAssessment>{};
      for (final CircleE2eeMember m in st.members) {
        t[m.userId] = await _svc.trust.assess(m.userId, m.devices.map((DeviceKey d) => d.fingerprint));
      }
      ({LaneStatus status, bool assist})? facts;
      if (st.isPrivate) {
        try {
          facts = await widget.laneFacts(widget.circle.id);
        } catch (_) {}
      }
      List<E2eeAlarm> la = <E2eeAlarm>[];
      try {
        la = (await _svc.laneAlarmList()).where((E2eeAlarm a) => a.circleId == widget.circle.id).toList();
      } catch (_) {}
      // Admin recommends trusting the server, its key is pinned, and this person
      // has not allowed it (and has not dismissed the notice). Never nags again.
      bool prompt = false;
      if (st.isPrivate && !widget.circle.e2eeServerMember) {
        try {
          if (await _svc.api.trustedServerDefault()) {
            final ServerMemberState ss = await _svc.api.serverMemberState(widget.circle.id);
            prompt = ss.enabled && ss.device != null && !ss.myConsent && !await widget.promptStore.dismissed(widget.circle.id);
          }
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _laneAlarms = la;
        _laneFacts = facts;
        _showTrustPrompt = prompt;
        _state = st;
        _pending = p;
        _trust = t;
        _me = id?.userId ?? '';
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

  Future<void> _run(Future<void> Function() f, String done) async {
    setState(() => _busy = true);
    try {
      await f();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _isCreator => _state?.createdBy != null && _state!.createdBy == _me;

  Future<void> _openMembers() async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => CircleDetailScreen(circle: widget.circle)));
    if (mounted) _load();
  }

  /// Turns the owner-approval rule on (creator, with password) or off (any admin).
  Future<void> _setOwnerApproval(bool on) async {
    if (!on) {
      final bool ok = await showDsConfirm(context,
          title: 'Turn off owner approval?',
          message: 'A new phone of the owner will need another admin to approve it again.',
          confirmLabel: 'Turn off');
      if (ok) await _run(() => _svc.setOwnerApproval(widget.circle.id, false), 'Owner approval is off');
      return;
    }
    final auth = await askOwnerStepUp(context,
        title: 'Turn on owner approval?',
        message: 'You created this circle, so you could then approve your own new phone without a second admin. '
            'Everyone in the circle is told when you do. Someone who steals your password could do the same, '
            'so also keep your recovery phrase and add a second admin.',
        confirmLabel: 'Turn on');
    if (auth == null) return;
    await _run(() => _svc.setOwnerApproval(widget.circle.id, true, password: auth.password, totpCode: auth.totp), 'Owner approval is on');
  }

  /// "Repair encryption": re-publishes this phone's key, gets it approved (the owner approves their own phone after
  /// the password), fetches the circle key and shares it with waiting members. Asks only for what a step needs.
  Future<void> _repair() async {
    setState(() => _busy = true);
    try {
      String? password, totp;
      bool newKey = false;
      RepairResult r = await _svc.repairOwnEncryption(widget.circle.id);
      for (int i = 0; i < 3; i++) {
        if (!mounted) return;
        if (r.status == RepairStatus.needsPassword) {
          final auth = await askOwnerStepUp(context,
              title: 'Repair encryption?',
              message: 'You created this circle, so you can approve this phone yourself. Confirm with your password. '
                  'The other members are told.',
              confirmLabel: 'Repair');
          if (auth == null) return;
          password = auth.password;
          totp = auth.totp;
        } else if (r.status == RepairStatus.needsNewKey && widget.circle.isAdmin && !newKey) {
          final bool ok = await showDsConfirm(context,
              title: 'Publish a new circle key?',
              message: '${r.message}\n\nOlder locations and messages in this circle will not be readable on this phone.',
              confirmLabel: 'Publish new key');
          if (!ok) return;
          newKey = true;
        } else {
          break;
        }
        r = await _svc.repairOwnEncryption(widget.circle.id, password: password, totpCode: totp, publishNewKeyIfLost: newKey);
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message)));
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approveAsOwner(DeviceKey key) async {
    final auth = await askOwnerStepUp(context,
        title: 'Approve this phone as owner?',
        message: 'Your new key ${key.short} will be approved without a second admin. The other members are told.',
        confirmLabel: 'Approve');
    if (auth == null) return;
    await _run(() => _svc.approveDevice(widget.circle.id, key, password: auth.password, totpCode: auth.totp), 'This phone is approved');
  }

  /// Shows who is asking, for which circle, and the safety number. Returns the keys that number is made of when the
  /// user states that it matches, else null.
  Future<List<DeviceKey>?> _confirmRequest(PendingItem item, {required bool newPhone}) async {
    final r = await _svc.safetyWith(item.key.userId, about: item.key);
    if (!mounted) return null;
    final String? known = item.key.userName;
    final String name = known ?? 'this member';
    final bool? ok = await showDsDialog<bool>(
      context,
      builder: (BuildContext ctx) => DsDialog(
        title: 'Is this really $name?',
        message: '${known ?? 'A member'} is asking for the key to this circle${newPhone ? ' with a new phone' : ''}.',
        actionsGap: AppSpace.s10,
        actions: <Widget>[
          DsButton(
            label: newPhone ? 'It matches: approve' : 'It matches: share key',
            height: 52,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
          DsButton.secondary(label: 'Does not match', height: 48, onPressed: () => Navigator.of(ctx).pop(false)),
        ],
        children: <Widget>[
          if (!newPhone) DsFact(label: 'Reason', value: '${item.result.reason}.'),
          // The only circles this request can ever affect are ones both of us are in.
          DsFact(label: 'Circle', value: '${widget.circle.name}. Only circles you both belong to are ever shared.'),
          DsFact(label: 'New key', value: item.key.short, mono: true),
          DigitBlock(digits: r.number, label: 'Safety number', copyLabel: null),
          Text(
            'Ask ${known ?? 'them'} to read their number to you, in person or on a call you trust.',
            style: AppType.text.copyWith(color: DsColors.of(ctx).textSecondary),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.xs),
            child: DsNotice(
              tone: DsNoticeTone.warning,
              icon: OrbIcons.warningPlain,
              lineHeight: 19 / 13,
              title: 'Continue only if every group matches',
              message: 'If it does not, someone may be impersonating ${known ?? 'them'}.',
            ),
          ),
        ],
      ),
    );
    return ok == true ? r.theirs : null;
  }

  @override
  Widget build(BuildContext context) {
    final bool failed = _error != null && !_loading;
    return DsScreen(
      title: '${widget.circle.name} encryption',
      onRefresh: _loading || failed ? null : _load,
      body: failed
          ? (_errorCause != null
              ? LoadStateView.forError(_errorCause!, onRetry: _load)
              : LoadStateView(error: _error, offline: false, onRetry: _load))
          : null,
      children: _loading ? const <Widget>[DsSkeletonList(rows: 5)] : (failed ? const <Widget>[] : _page(_state!)),
    );
  }

  /// This phone's own key, waiting for approval: plain words and the right action.
  Widget _ownWaitingCard(CircleE2eeState st, PendingItem p) {
    final OwnKeyApproval a = E2eeService.ownKeyApproval(st, _me);
    final String names = a.otherAdminNames.isEmpty ? 'another admin' : a.otherAdminNames.join(' or ');
    final String text = switch (a.action) {
      OwnKeyAction.approveAsOwner => 'You created this circle, so you can approve it yourself. You\'ll confirm with your password.',
      OwnKeyAction.askOtherAdmin => 'Ask $names to open this circle in Encryption keys and approve it.',
      OwnKeyAction.soleAdminCanEnable =>
        'You\'re the only admin. Make another member an admin so they can approve this phone, or turn on owner approval for this circle.',
      OwnKeyAction.soleAdmin => 'You\'re the only admin. Make another member an admin so they can approve this phone.',
    };
    return DsNotice(
      key: Key('own-waiting-${p.key.deviceId}'),
      tone: DsNoticeTone.warning,
      icon: OrbIcons.phone,
      lineHeight: 19 / 13,
      title: 'Waiting for approval',
      message: text,
      actions: <Widget>[
        if (a.action == OwnKeyAction.approveAsOwner)
          DsButton(
            key: const Key('approve-as-owner'),
            label: 'Approve as owner',
            height: 48,
            onPressed: _busy ? null : () => _approveAsOwner(p.key),
          ),
        if (a.action == OwnKeyAction.soleAdminCanEnable)
          DsButton(
            key: const Key('enable-owner-approval'),
            label: 'Turn on owner approval',
            height: 48,
            onPressed: _busy ? null : () => _setOwnerApproval(true),
          ),
        if (a.action == OwnKeyAction.soleAdminCanEnable || a.action == OwnKeyAction.soleAdmin)
          DsButton.secondary(
            key: const Key('open-members'),
            label: 'Members',
            height: 48,
            onPressed: _busy ? null : _openMembers,
          ),
      ],
    );
  }

  /// Someone else's new phone or key. [share]: the key only has to be handed over; otherwise the phone needs approval.
  Widget _requestCard(PendingItem p, {required bool share, required bool admin, required bool first}) {
    final String? known = p.key.userName;
    final String name = known ?? 'A member';
    final String them = known ?? 'them';
    final bool can = share || admin;
    Future<void> act() async {
      final List<DeviceKey>? compared;
      try {
        compared = await _confirmRequest(p, newPhone: !share);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
        return;
      }
      if (compared == null) return;
      if (share) {
        await _run(() => _svc.confirmWrap(widget.circle.id, p.key, compared: compared), 'Key shared');
      } else {
        await _run(() => _svc.approveDevice(widget.circle.id, p.key), 'Approved for this circle');
      }
    }

    final VoidCallback? onPressed = _busy ? null : act;
    final String label = share ? 'Compare and share key' : 'Compare and approve';
    return DsNotice(
      key: Key('request-${p.key.deviceId}'),
      tone: DsNoticeTone.warning,
      icon: share ? OrbIcons.key : OrbIcons.phone,
      lineHeight: 19 / 13,
      title: share ? '$name needs the circle key' : '$name has a new phone to approve',
      message: share
          ? '${p.result.reason[0].toUpperCase()}${p.result.reason.substring(1)}. Compare safety numbers with $them, then share the key.'
          : (admin ? 'Compare safety numbers with $them first, then approve it.' : 'A circle admin must approve it.'),
      actions: <Widget>[
        if (can)
          first
              ? DsButton(label: label, height: 48, onPressed: onPressed)
              : DsButton.secondary(label: label, height: 48, onPressed: onPressed),
      ],
    );
  }

  /// Everything that waits for someone, most urgent first.
  List<Widget> _needs(CircleE2eeState st) {
    final bool admin = widget.circle.isAdmin;
    final List<PendingItem> own = _pending.waiting.where((PendingItem p) => p.key.userId == _me).toList();
    final List<PendingItem> others = _pending.waiting.where((PendingItem p) => p.key.userId != _me).toList();
    bool first = own.isEmpty;
    bool takeFirst() {
      final bool f = first;
      first = false;
      return f;
    }

    return <Widget>[
      for (final PendingItem p in own) _ownWaitingCard(st, p),
      for (final PendingItem p in others) _requestCard(p, share: false, admin: admin, first: admin && takeFirst()),
      for (final PendingItem p in _pending.needConfirm) _requestCard(p, share: true, admin: admin, first: takeFirst()),
      if (st.isPrivate && st.rekeyRequired)
        AlarmBanner(
          margin: 0,
          icon: OrbIcons.key,
          alarm: E2eeAlarm(AlarmKind.keyChanged, 'A new circle key is needed',
              'A member left or a key was revoked. ${!admin ? 'A circle admin has to publish a new key.' : own.isNotEmpty ? 'Get this phone approved first (see above), then publish a new key.' : 'Publish a new key so those who left cannot read what comes next.'}'),
          actions: <Widget>[
            if (admin)
              DsButton.secondary(
                key: const Key('publish-new-key'),
                label: 'Publish new key',
                height: 48,
                onPressed:
                    _busy || own.isNotEmpty ? null : () => _run(() async => _svc.bumpEpoch(widget.circle.id), 'New key published'),
              ),
          ],
        ),
      if (_showTrustPrompt)
        TrustedServerPrompt(
          onOpen: _openProcessing,
          onDismiss: () async {
            await widget.promptStore.dismiss(widget.circle.id);
            if (mounted) setState(() => _showTrustPrompt = false);
          },
        ),
    ];
  }

  Future<void> _openProcessing() async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute<void>(builder: (_) => ProcessingScreen(circle: widget.circle, service: _svc)));
    if (mounted) _load();
  }

  List<Widget> _page(CircleE2eeState st) {
    final bool admin = widget.circle.isAdmin;
    final bool legacy = widget.circle.e2eeServerMember;
    final List<Widget> needs = _needs(st);
    return <Widget>[
      for (final E2eeAlarm a in _laneAlarms) AlarmBanner(key: Key('lane-alarm-${a.circleId}'), alarm: a, margin: 0),
      DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
        if (st.isPrivate)
          DsListRow(
            leading: circleTile(context, OrbIcons.lock, tone: legacy ? DsTileTone.warning : DsTileTone.accent),
            title: 'Private circle',
            subtitle: legacy
                ? 'Old mode: the server can read this circle.'
                : 'Locations are encrypted on each phone. The server can read only members who allow server processing.',
            trailing: CircleRowInfo(
              title: 'Private circle',
              body: '${legacy ? 'The circle key is held by members\' phones AND by your Orbitly server (old trusted-server mode): the server can read this circle. An admin can upgrade it under Server processing.' : 'The circle key is held only by members\' phones. The server cannot read what is sealed for phones only. Members who allow server processing under "Server processing" can be read by the server.'}'
                  '\n\nAdvanced: key epoch ${st.epoch}. Keys registered: '
                  '${st.members.map((CircleE2eeMember m) => '${m.name} ${m.devices.length}').join(', ')}.',
            ),
          )
        else
          DsListRow(
            leading: circleTile(context, OrbIcons.globe),
            title: 'Normal circle',
            subtitle: 'Not encrypted. Admins can turn on "Private circle".',
          ),
      ]),
      if (needs.isNotEmpty) ...<Widget>[
        ...circleSection('Needs you'),
        ...needs,
      ],
      ...circleSection('Members'),
      DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
        for (final CircleE2eeMember m in st.members) _memberRow(m),
      ]),
      ...circleSection('Settings'),
      DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
        if (st.isPrivate) ...<Widget>[
          DsListRow(
            key: const Key('processing-row'),
            leading: circleTile(context, OrbIcons.server),
            title: 'Server processing',
            subtitle: _laneFacts == null && !legacy
                ? processingRowSubtitle(legacy: legacy)
                : '${processingRowSubtitle(legacy: legacy, facts: _laneFacts)}. Where your data is processed.',
            chevron: true,
            onTap: _busy ? null : _openProcessing,
          ),
          DsListRow(
            leading: circleTile(context, OrbIcons.devices),
            title: 'Approve a viewer or bridge',
            subtitle: 'Web viewer or Dawarich bridge',
            chevron: true,
            onTap: _busy
                ? null
                : () async {
                    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
                        builder: (_) => ViewerApprovalScreen(circle: widget.circle, service: _svc)));
                    if (mounted) _load();
                  },
          ),
          if (admin && st.createdBy != null)
            DsToggleRow(
              key: const Key('owner-approval-toggle'),
              leading: circleTile(context, OrbIcons.shieldCheck),
              title: 'Owner approval',
              subtitle: _isCreator
                  ? 'Off: your new phone needs another admin to approve it. On: you can approve it yourself with your '
                      'password, and members are told.'
                  : 'Off: a new phone of the owner needs another admin to approve it. On: the owner can approve it with '
                      'their password, and members are told. Only the owner can turn it on; any admin can turn it off.',
              value: st.ownerApproval,
              onChanged: _busy || (!st.ownerApproval && !_isCreator) ? null : _setOwnerApproval,
            ),
        ],
        DsListRow(
          key: const Key('repair-encryption'),
          leading: circleTile(context, OrbIcons.wrench),
          title: 'Repair encryption',
          subtitle: 'Use this if this phone can\'t see this circle\'s members or locations. Nothing is deleted.',
          chevron: true,
          onTap: _busy ? null : _repair,
        ),
      ]),
    ];
  }

  Widget _memberRow(CircleE2eeMember m) {
    final bool me = m.userId == _me;
    final TrustLevel level = _trust[m.userId]?.level ?? TrustLevel.unseen;
    final bool narrow = circleTight(context);
    // A phone that still waits for approval has a key, only not one this phone has accepted yet.
    final Widget? badge = me
        ? null
        : VerifiedBadge(level: level == TrustLevel.unseen && m.devices.isNotEmpty ? TrustLevel.seen : level);
    final String sub = m.devices.isEmpty
        ? 'No key yet'
        : m.devices.any((DeviceKey d) => d.approved == false)
            ? 'New phone to approve'
            : m.devices.any((DeviceKey d) => d.ownerApproved)
                ? 'Approved by the owner without a second admin'
                : (level == TrustLevel.verified ? 'Safety number compared' : 'Ready');
    return DsListRow(
      leading: CirclePersonAvatar(id: m.userId, name: m.name, you: me),
      title: me ? '${m.name} (you)' : m.name,
      subtitle: narrow ? null : sub,
      // At large text the badge would be cut off next to the name; it goes under it.
      subtitleWidget: !narrow
          ? null
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              CircleNote(sub, line: 18),
              if (badge != null) ...<Widget>[const SizedBox(height: AppSpace.xs), badge],
            ]),
      trailing: narrow ? null : badge,
      chevron: !me && m.devices.isNotEmpty,
      onTap: (me || m.devices.isEmpty)
          ? null
          : () async {
              await Navigator.of(context).push<void>(MaterialPageRoute<void>(
                  builder: (_) => MemberSafetyScreen(
                      userId: m.userId,
                      name: m.name,
                      service: _svc,
                      ownerApprovedDeviceIds: <String>{for (final DeviceKey d in m.devices) if (d.ownerApproved) d.deviceId})));
              if (mounted) _load();
            },
    );
  }
}
