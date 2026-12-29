import 'package:flutter/foundation.dart' show TargetPlatform, debugPrint, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/circle.dart';
import '../services/circle_service.dart';
import '../services/e2ee/e2ee_app.dart';
import '../services/e2ee/e2ee_models.dart';
import '../services/e2ee/e2ee_service.dart';
import '../services/e2ee/e2ee_trust.dart';
import '../services/e2ee/e2ee_vault.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import 'encryption_circle_screen.dart';
import 'encryption_widgets.dart';
import 'key_log_screen.dart';
import 'security_widgets.dart';
import 'link_device_screen.dart';
import 'recovery_screens.dart';

/// Settings > Security > Encryption keys. Plain status and the two everyday actions up top; the technical items sit under Advanced.
///
/// Shows this phone's key fingerprint (large, copyable, QR), when it was made,
/// where its storage key lives, a "Check server record" action, per-circle
/// encryption status and the way into each member's safety number.
class EncryptionKeysScreen extends StatefulWidget {
  const EncryptionKeysScreen({super.key, this.service, this.circles});
  final E2eeService? service;
  final CircleService? circles;

  @override
  State<EncryptionKeysScreen> createState() => _EncryptionKeysScreenState();
}

class _CircleRow {
  _CircleRow(this.circle, this.state);
  final Circle circle;
  final CircleE2eeState? state;
}

class _EncryptionKeysScreenState extends State<EncryptionKeysScreen> {
  E2eeService get _svc => widget.service ?? E2eeApp.service;
  CircleService get _circles => widget.circles ?? CircleService.instance;

  LocalIdentity? _id;
  String _digits = '';
  DeviceKey? _myRecord;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  /// What failed, so the error state can name the cause (see describeError).
  Object? _errorCause;
  ServerRecordCheck? _check;
  List<_CircleRow> _rows = <_CircleRow>[];
  List<E2eeAlarm> _alarms = <E2eeAlarm>[];
  KeystoreStatus? _store;

  /// A key this phone had before (archived by "Set this phone up again" or an account switch) that still opens.
  VaultArchiveSet? _restorable;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Findings about one moment: they stay until the person puts them away. The others show a state and go when it ends.
  static const Set<AlarmKind> _dismissible = <AlarmKind>{
    AlarmKind.userReset, AlarmKind.epochByUnverified, AlarmKind.ownerApproved, AlarmKind.ownerApprovalPolicy,
    AlarmKind.invalidSelfApproval, AlarmKind.circleKeyRefused, AlarmKind.senderKeyRefused, AlarmKind.ownKeysReset, AlarmKind.logProblem,
  };

  /// Set when this phone's own key cannot be used (the screen then offers the repair).
  LocalKeyProblem? _keyProblem;

  /// The exception behind [_keyProblem] (its cause decides the wording and whether the owner-note repair is offered).
  LocalKeyException? _keyError;

  /// What the last "Repair" tap found, in words.
  String? _repairNote;

  Future<void> _load() async {
    // Try again (and the first look) asks the server about a damaged id note at once, not on the automatic schedule.
    _svc.forgetRepairThrottle();
    setState(() {
      _loading = true;
      _error = null;
      _errorCause = null;
      _keyProblem = null;
      _keyError = null;
    });
    try {
      final LocalIdentity? id = await _svc.identity();
      final List<DeviceKey> mine = id == null ? <DeviceKey>[] : await _svc.api.myKeys();
      DeviceKey? rec;
      for (final DeviceKey k in mine) {
        if (id != null && k.deviceId == id.deviceId && k.isActive) rec = k;
      }
      final List<_CircleRow> rows = <_CircleRow>[];
      final Map<String, String> circleNames = <String, String>{};
      final Map<String, String> userNames = <String, String>{};
      if (rec != null) {
        for (final Circle c in await _circles.listCircles()) {
          circleNames[c.id] = c.name;
          CircleE2eeState? st;
          try {
            st = await _svc.api.circleState(c.id);
            for (final CircleE2eeMember m in st.members) {
              userNames[m.userId] = m.name;
            }
            await _svc.rememberPeers(st);
            if (st.isPrivate) {
              await _svc.syncCircleKeys(c.id);
              await _svc.processPending(c.id);
            }
            await _checkPendingInviter(c.id);
          } catch (_) {
            // A circle that fails to load is shown without status.
          }
          rows.add(_CircleRow(c, st));
        }
      }
      List<E2eeAlarm> alarms = <E2eeAlarm>[];
      if (rec != null) {
        final LogSync ls = await _svc.syncLog(userNames: userNames, circleNames: circleNames);
        alarms = await _withKept(ls.alarms);
        for (final _CircleRow r in rows) {
          final CircleE2eeState? st = r.state;
          if (st == null) continue;
          for (final CircleE2eeMember m in st.members) {
            if (m.userId == id?.userId) continue;
            final TrustAssessment a = await _svc.trust.assess(m.userId, m.devices.map((DeviceKey d) => d.fingerprint));
            if (a.alarming) {
              alarms = <E2eeAlarm>[
                ...alarms,
                E2eeAlarm(AlarmKind.verifiedKeyChanged, '${m.name}\'s encryption key changed',
                    'You verified ${m.name} before, and their keys are now different. '
                    'This can happen when they get a new phone, but it is also what an '
                    'attacker would cause. Do not trust new messages from ${m.name} until you '
                    'compare the safety number in person.',
                    userId: m.userId),
              ];
            }
          }
        }
      }
      final String? pendingInviter = rec == null ? null : await _svc.trust.pendingInviter();
      if (pendingInviter != null && rows.isNotEmpty) {
        alarms = <E2eeAlarm>[
          ...alarms,
          const E2eeAlarm(
              AlarmKind.inviterMismatch,
              'The person who invited you could not be matched',
              'The invite link carried the inviter\'s key fingerprint, but none of the keys the server shows in your circles matches it. '
              'Either you joined a circle by another route, or the server is showing you a different key than the one the inviter has. '
              'Compare safety numbers with the inviter in person before trusting this circle.'),
        ];
      }
      final KeystoreStatus store = await _svc.vault.status();
      VaultArchiveSet? restorable;
      if (id == null) {
        try {
          restorable = await _svc.restorableIdentity();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _restorable = restorable;
        _id = id;
        _myRecord = rec;
        _rows = rows;
        _alarms = alarms;
        _store = store;
        _loading = false;
      });
      if (id != null) {
        final String d = await id.digits;
        if (mounted) setState(() => _digits = d);
      }
    } on SessionExpiredException {
      return;
    } on VaultInvalidatedException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _keyProblem = LocalKeyProblem.invalidated;
        _error = 'This phone\'s key storage was reset (for example the screen lock was removed). '
            'The private keys cannot be read any more. Set this phone up again, then restore with your recovery phrase '
            'or link it from your other phone.';
      });
    } on LocalKeyException catch (e) {
      // Stored but unreadable: not a network problem, and Retry alone will not fix it. Say what is wrong when it is
      // known (the cause is also in the storage events and the Diagnostics report), and offer the way out.
      debugPrint('encryption keys: ${e.toString()}');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _keyProblem = e.problem;
        _keyError = e;
        final DeviceRepair? tried = DeviceRepair.values.asNameMap()[e.repair];
        if (tried != null) _repairNote = _deviceRepairWords(tried);
        _error = e.problem == LocalKeyProblem.locked
            ? e.message
            : '${e.whatIsWrong.isNotEmpty ? e.whatIsWrong : e.screenMessage}'
                '${e.reasonCode.isEmpty ? '' : ' (Reason: ${e.reasonCode}.)'}';
      });
    } on VaultLockedException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _keyProblem = LocalKeyProblem.locked;
        _error = const LocalKeyException(LocalKeyProblem.locked).message;
        _errorCause = const LocalKeyException(LocalKeyProblem.locked);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = errorText(e);
        _errorCause = e;
      });
    }
  }

  /// [now] plus what was found earlier in the background; from here on the person has seen them.
  Future<List<E2eeAlarm>> _withKept(List<E2eeAlarm> now) async {
    final Set<String> ids = <String>{for (final E2eeAlarm a in now) a.id};
    final List<E2eeAlarm> all = <E2eeAlarm>[...now, for (final E2eeAlarm a in await _svc.trust.keptAlarms()) if (ids.add(a.id)) a];
    await _svc.trust.markAlarmsSeen();
    return all;
  }

  Future<void> _dismissAlarm(E2eeAlarm a) async {
    await _svc.trust.dropAlarm(a.id);
    if (mounted) setState(() => _alarms = _alarms.where((E2eeAlarm x) => x.id != a.id).toList());
  }

  Future<void> _checkPendingInviter(String circleId) async {
    final String? fp = await _svc.trust.pendingInviter();
    if (fp == null) return;
    final String? who = await _svc.checkInviter(circleId, fp);
    if (who != null) await _svc.trust.clearPendingInviter();
  }

  Future<void> _setup() async {
    setState(() => _busy = true);
    try {
      await _svc.registerThisDevice(label: 'This phone');
      await _load();
    } on NeedsCrossSignatureException {
      if (!mounted) return;
      setState(() => _busy = false);
      await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => LinkDeviceScreen(service: _svc, role: LinkRole.newPhone)));
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restorePrevious() async {
    final VaultArchiveSet? set = _restorable;
    if (set == null) return;
    setState(() => _busy = true);
    try {
      await _svc.restoreArchivedIdentity(set);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkServer() async {
    setState(() => _busy = true);
    try {
      final ServerRecordCheck c = await _svc.checkServerRecord();
      if (mounted) setState(() => _check = c);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final bool repair = _keyProblem == LocalKeyProblem.unreadable || _keyProblem == LocalKeyProblem.invalidated;
    final bool failed = !_loading && _error != null && !repair;
    return DsScreen(
      title: 'Encryption keys',
      onRefresh: _loading || _error != null ? null : _load,
      body: failed
          ? (_errorCause != null
              ? LoadStateView.forError(_errorCause!, onRetry: _load)
              : LoadStateView(error: _error, offline: false, onRetry: _load))
          : null,
      children: _loading
          ? const <Widget>[DsSkeletonList(rows: 5)]
          : _error != null
              ? (repair ? _repairView() : const <Widget>[])
              : _page(),
    );
  }

  List<Widget> _page() {
    final LocalIdentity? id = _id;
    final bool ready = id != null && _myRecord != null;
    return <Widget>[
      for (final E2eeAlarm a in _alarms)
        AlarmBanner(alarm: a, margin: 0, onDismiss: _dismissible.contains(a.kind) || (a.kind == AlarmKind.verifiedKeyChanged && a.seq != null) ? () => _dismissAlarm(a) : null),
      if (ready) _statusCard() else _setupCard(id),
      if (ready) ...<Widget>[
        ...circleSection('Recovery and devices'),
        DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
          DsListRow(
            key: const Key('keys-recovery'),
            leading: circleTile(context, OrbIcons.key),
            title: 'Recovery phrase',
            subtitle: 'Write down 24 words to get your circles back on a new phone.',
            chevron: true,
            onTap: () => _push(RecoverySetupScreen(service: _svc)),
          ),
          DsListRow(
            key: const Key('keys-link'),
            leading: circleTile(context, OrbIcons.phone),
            title: 'Link another phone',
            subtitle: 'Add a new phone, or approve one from here',
            chevron: true,
            onTap: () => _push(LinkDeviceScreen(service: _svc)),
          ),
        ]),
        const DsNotice(
          tone: DsNoticeTone.warning,
          icon: OrbIcons.warningPlain,
          lineHeight: 19 / 13,
          message: 'If you lose every phone and the recovery phrase, nobody can recover your encrypted circles, not even '
              'the server operator.',
        ),
      ],
      if (_rows.isNotEmpty) ...<Widget>[
        ...circleSection('Circles'),
        DsRowGroup(
          metrics: DsRowMetrics.roomy,
          children: <Widget>[for (final _CircleRow r in _rows) _circleRow(r)],
        ),
      ],
      if (ready)
        CircleFoldCard(
          headerKey: const Key('keys-advanced'),
          title: 'Advanced',
          gap: AppSpace.s14,
          headerHeight: 28,
          children: _advanced(id),
        ),
    ];
  }

  Widget _statusCard() {
    final bool lockedOk = _store?.usableWhileLocked ?? true;
    return DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
      DsListRow(
        key: const Key('keys-status'),
        leading: circleTile(context, OrbIcons.shieldCheck, tone: DsTileTone.accent),
        title: 'Keys are safe on this phone',
        subtitle: '${lockedOk ? 'They never leave it and work with the screen locked.' : 'They never leave it. Unlock the phone once to finish updating.'} '
            'The server only stores public keys and scrambled copies it cannot read.',
      ),
    ]);
  }

  /// This phone's stored key cannot be read. When the cause is known the screen says what is wrong in plain words;
  /// "Try again" re-runs the check (and the automatic repair of the account note); the way out of last resort is to
  /// put the unreadable copy aside and set the phone up again (restore with the recovery phrase, link from another
  /// phone, or new keys).
  List<Widget> _repairView() {
    final DsColors c = DsColors.of(context);
    final bool ownerNote = _keyError?.ownerRepairable ?? false;
    final bool deviceNote = _keyError?.deviceIdRepairable ?? false;
    // The stored key has the wrong size (the id note was found damaged first): there is nothing to check the server's
    // key against, so Repair would only answer "could not be checked".
    final bool canRepairDevice = deviceNote && _keyError?.repair != DeviceRepair.noKey.name;
    final bool canRepair = ownerNote || canRepairDevice;
    final bool intact = _keyError?.keyIntact ?? false;
    Widget card(String title, String text, Widget button) => DsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: dsSpaced(<Widget>[CircleCardTitle(title), CircleNote(text), button], AppSpace.s10),
          ),
        );
    return <Widget>[
      Semantics(
        header: true,
        child: Text(
          ownerNote
              ? 'This phone lost the note of which account its key belongs to'
              : deviceNote
                  ? "This phone's key is stored, but the note of its id is ${_keyError?.cause == KeyCause.deviceIdMissing ? 'missing' : 'damaged'}"
                  : "This phone's encryption key can't be read",
          key: const Key('keys-repair-title'),
          style: AppType.title.copyWith(height: 27 / 20, color: c.text),
        ),
      ),
      Text(
        ownerNote ? 'The key itself is still stored on this phone.' : (_error ?? ''),
        style: AppType.text.copyWith(color: c.textSecondary),
      ),
      if (_repairNote != null)
        Semantics(
          liveRegion: true,
          child: DsNotice(
            tone: DsNoticeTone.warning,
            icon: OrbIcons.warningPlain,
            lineHeight: 19 / 13,
            child: Text(_repairNote!, key: const Key('keys-repair-note')),
          ),
        ),
      if (canRepair)
        card(
          'Repair',
          ownerNote
              ? 'Writes that note again, but only after the server confirms that this phone\'s key belongs to your account. '
                  'The key itself is never touched.'
              : 'Writes that id again, but only after the server confirms which id belongs to this phone\'s key. The key '
                  'itself is never touched.',
          DsButton(
            key: Key(ownerNote ? 'keys-repair-owner' : 'keys-repair-device'),
            label: 'Repair',
            icon: OrbIcons.wrench,
            height: 52,
            onPressed: _busy ? null : (ownerNote ? _repairOwner : _repairDevice),
          ),
        ),
      card(
        'Try again',
        'Right after an app update or a restart this can be temporary. Try again first, or restart the phone. Nothing is '
            'deleted while you wait.',
        canRepair
            ? DsButton.secondary(label: 'Try again', icon: OrbIcons.history, height: 48, onPressed: _busy ? null : _load)
            : DsButton(label: 'Try again', icon: OrbIcons.history, height: 52, onPressed: _busy ? null : _load),
      ),
      ...circleSection('Only if nothing above helps'),
      card(
        'Set this phone up again',
        'Then restore with your recovery phrase, or link this phone from your other phone. '
            '${intact ? 'The stored key is put aside, not deleted. ' : ''}'
            'If neither is possible you create new keys: the other members see that your key changed, and an admin shares '
            'the circle keys with this phone again.',
        DsButton(
          key: const Key('keys-repair-reset'),
          label: 'Set this phone up again',
          style: DsPillStyle.softDanger,
          height: 48,
          onPressed: _busy ? null : _repair,
        ),
      ),
      // The exact cause with its reason code, for a support question.
      if (ownerNote) CircleNote(_error ?? ''),
    ];
  }

  /// "Repair": writes the account note again once the server confirms this phone's key (see
  /// [E2eeService.repairOwnerRecord]). Never changes the key.
  Future<void> _repairOwner() async {
    setState(() {
      _busy = true;
      _repairNote = null;
    });
    OwnerRepair r;
    try {
      r = await _svc.repairOwnerRecord();
    } catch (e) {
      debugPrint('encryption keys: owner repair failed (${e.runtimeType})');
      r = OwnerRepair.offline;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _repairNote = switch (r) {
        OwnerRepair.repaired || OwnerRepair.notNeeded => null,
        OwnerRepair.offline => 'The server could not be asked just now, so nothing was changed. Check the connection and tap Repair again.',
        OwnerRepair.notOurs => 'Your account does not list this phone\'s key as active, so nothing was changed. '
            'Use Set this phone up again, then restore or link this phone.',
        OwnerRepair.otherAccount => 'The key on this phone belongs to another account, so nothing was changed.',
        OwnerRepair.noAccount => 'The app could not tell which account is signed in. Sign in again, then tap Repair.',
        OwnerRepair.noKey => 'The stored key could not be checked, so nothing was changed.',
      };
    });
    if (r == OwnerRepair.repaired || r == OwnerRepair.notNeeded) await _load();
  }

  /// What a repair of the id note found, in words for the screen.
  String? _deviceRepairWords(DeviceRepair r) => switch (r) {
        DeviceRepair.repaired || DeviceRepair.notNeeded => null,
        DeviceRepair.offline => 'The server could not be asked just now, so nothing was changed. Check the connection and tap Repair again.',
        DeviceRepair.notOurs => 'The server has no record of this key under your account, so the id cannot be filled in and nothing was changed. '
            'The way out is Set this phone up again, then restore or link this phone.',
        DeviceRepair.ambiguous => 'The server lists this key more than once, so which id belongs to this phone cannot be told and nothing was changed. '
            'Use Set this phone up again, then restore or link this phone.',
        DeviceRepair.otherAccount => 'The key on this phone belongs to another account, so nothing was changed.',
        DeviceRepair.noAccount => 'The app could not tell which account is signed in. Sign in again, then tap Repair.',
        DeviceRepair.noKey => 'The stored key could not be checked, so nothing was changed.',
        DeviceRepair.notSaved => 'The server knows this key, but this phone could not save the id in its secure storage. Nothing was changed. '
            'Restart the phone, then tap Repair again.',
      };

  /// "Repair" for a damaged id note: writes the id the server lists for this key (see [E2eeService.repairDeviceId]).
  /// Never changes the key.
  Future<void> _repairDevice() async {
    setState(() {
      _busy = true;
      _repairNote = null;
    });
    DeviceRepair r;
    try {
      r = await _svc.repairDeviceId();
    } catch (e) {
      debugPrint('encryption keys: id repair failed (${e.runtimeType})');
      r = DeviceRepair.offline;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _repairNote = _deviceRepairWords(r);
    });
    if (r == DeviceRepair.repaired || r == DeviceRepair.notNeeded) await _load();
  }

  Future<void> _repair() async {
    final bool ok = await showDsConfirm(
      context,
      title: 'Set this phone up again?',
      message: 'The key stored on this phone cannot be read, so it is put aside on this phone (kept, not deleted, so it '
          'can be brought back if it becomes readable again). The copy kept for reinstalls (see Settings, Security) is '
          'not deleted: if the server still lists that key, this phone gets the very same key back by itself. Nothing is '
          'deleted on the server. Otherwise, restore with your recovery phrase or link this phone from your other phone, so it gets your '
          'circles back. If neither is possible, create new keys: the other members will see that your key changed, and '
          'an admin shares the circle keys with this phone again.',
      confirmLabel: 'Remove and set up',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await _svc.eraseLocalKeys(keepReinstallCopy: true);
    } catch (e) {
      debugPrint('encryption keys: erase failed (${e.runtimeType})');
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  Widget _setupCard(LocalIdentity? id) => DsCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: dsSpaced(<Widget>[
            const CircleCardTitle('This phone has no registered key'),
            const CircleNote('Create the keys on this phone and register their public halves with the server. '
                'If your account already has keys, you will be asked to link this phone from your other phone or restore with your recovery phrase.'),
            if (id == null && _restorable != null)
              DsButton(
                key: const Key('keys-restore-previous'),
                label: 'Bring back the key this phone had before',
                icon: OrbIcons.history,
                height: 52,
                onPressed: _busy ? null : _restorePrevious,
              ),
            if (id == null && _restorable != null)
              DsButton.secondary(label: 'Create keys on this phone', icon: OrbIcons.key, height: 48, onPressed: _busy ? null : _setup)
            else
              DsButton(label: 'Create keys on this phone', icon: OrbIcons.key, height: 52, onPressed: _busy ? null : _setup),
            DsButton.secondary(
              key: const Key('keys-setup-restore'),
              label: 'Restore with recovery phrase',
              icon: OrbIcons.history,
              height: 48,
              onPressed: _busy ? null : () => _push(RestoreScreen(service: _svc, circles: _circles)),
            ),
          ], AppSpace.s10),
        ),
      );

  List<Widget> _advanced(LocalIdentity id) {
    final DsColors c = DsColors.of(context);
    final KeystoreStatus? store = _store;
    final Widget facts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        CircleNote('Short form: ${id.short}\nCreated: ${formatDate(_myRecord!.createdAt)}', line: 18, color: c.textSecondary),
        const SizedBox(height: 6),
        const CircleNote('Another person can scan this and read the numbers to compare them.', line: 18),
      ],
    );
    final Widget qr = Semantics(
      image: true,
      label: 'QR code of this phone\'s fingerprint',
      child: Container(
        width: 148,
        height: 148,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFFAFAFA), borderRadius: BorderRadius.circular(AppRadius.md)),
        child: _digits.isEmpty ? null : QrImageView(data: 'Orbitly key\n$_digits', size: 132, padding: EdgeInsets.zero),
      ),
    );
    return <Widget>[
      DigitBlock(digits: _digits.isEmpty ? '...' : _digits, label: 'This phone\'s fingerprint', copyLabel: 'Copy fingerprint'),
      if (DsListRow.compactFor(context)) ...<Widget>[
        Center(child: qr),
        facts,
      ] else
        Row(children: <Widget>[qr, const SizedBox(width: AppSpace.s14), Expanded(child: facts)]),
      CircleNote(
        'Key storage: ${store?.label ?? '...'}. '
        '${store == null ? '' : '${store.usableWhileLocked ? 'Keys available while locked' : 'Keys only work while the phone is unlocked'}. '}'
        '${defaultTargetPlatform == TargetPlatform.iOS ? 'Only the key that protects your private keys on this phone lives in the iPhone Keychain (in the Secure Enclave when this iPhone has one).' : 'Only the key that protects your private keys on this phone lives in the Android Keystore.'} '
        'The encryption itself runs in the app, not in secure hardware.',
        key: const Key('keystore-level'),
      ),
      DsButton.secondary(
        label: 'Check my keys with the server',
        icon: OrbIcons.check,
        height: 48,
        onPressed: _busy ? null : _checkServer,
      ),
      if (_check != null) ServerRecordCard(check: _check!),
      DsRowGroup(nested: true, metrics: DsRowMetrics.roomy, children: <Widget>[
        DsListRow(
          leading: circleTile(context, OrbIcons.history),
          title: 'Restore on a new phone',
          subtitle: 'Use your recovery phrase',
          chevron: true,
          onTap: () => _push(RestoreScreen(service: _svc, circles: _circles)),
        ),
        DsListRow(
          leading: circleTile(context, OrbIcons.list),
          title: 'Key history',
          subtitle: 'Spots a server that changes key history',
          chevron: true,
          onTap: () => _push(KeyLogScreen(service: _svc)),
        ),
      ]),
    ];
  }

  Widget _circleRow(_CircleRow r) {
    final CircleE2eeState? st = r.state;
    final bool private = st?.isPrivate ?? false;
    final bool action = private && st!.rekeyRequired;
    final bool narrow = circleTight(context);
    return DsListRow(
      leading: circleTile(context, private || st == null ? OrbIcons.lock : OrbIcons.globe),
      title: r.circle.name,
      subtitle: st == null
          ? 'Status unavailable'
          : action
              ? 'Private, new key needed'
              : private
                  // The badge says it, unless there is no room for one.
                  ? (narrow ? 'Private' : null)
                  : 'Normal circle, not encrypted',
      trailing: narrow || !private
          ? null
          : action
              ? const DsBadge('Action needed', tone: DsBadgeTone.warning)
              : const DsBadge('Private', tone: DsBadgeTone.accent),
      chevron: true,
      onTap: st == null ? null : () => _push(EncryptionCircleScreen(circle: r.circle, service: _svc)),
    );
  }
}
