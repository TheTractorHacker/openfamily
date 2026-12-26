import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/circle.dart';
import '../services/api_client.dart';
import '../services/e2ee/e2ee_crypto.dart';
import '../services/e2ee/e2ee_service.dart';
import '../services/e2ee/lanes_store.dart';
import '../services/e2ee/processing_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import '../widgets/processing_widgets.dart';
import '../widgets/server_prompts.dart' show remindMessageText;
import 'encryption_widgets.dart' show DigitBlock;
import 'legacy_upgrade_screen.dart';
import 'processing_policy_screen.dart';
import 'trusted_server_screen.dart';

/// Circle > Encryption keys > this circle > Server processing.
///
/// Two layers (PRIVACY_PROCESSING 10.2): the circle admin decides whether server
/// processing is AVAILABLE; every member decides for their OWN data. Nobody can
/// opt another member in. Everything shown here was verified on this phone
/// against the signed key log.
class ProcessingScreen extends StatefulWidget {
  const ProcessingScreen({super.key, required this.circle, this.controller, this.service});
  final Circle circle;
  final ProcessingController? controller;

  /// Only used to open the old trusted-server screen of a legacy circle.
  final E2eeService? service;

  @override
  State<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends State<ProcessingScreen> {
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

  Future<void> _load({bool force = false}) async {
    setState(() {
      _loading = _s == null;
      _error = null;
    });
    try {
      final ProcessingSnapshot s = await _c.load(widget.circle.id, force: force);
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

  void _say(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _run(Future<void> Function() f, String done) async {
    setState(() => _busy = true);
    try {
      await f();
      _say(done);
    } catch (e) {
      _say(processingErrorText(e, step: 'That did not go through.').message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load(force: true);
  }

  // ------------------------------------------------------------- my choice

  Future<void> _optOut() async {
    bool del = true;
    final bool? ok = await showDsDialog<bool>(
      context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter set) => DsDialog(
          title: ProcessingCopy.optOutTitle,
          message: ProcessingCopy.optOutIntro,
          actionsGap: AppSpace.s10,
          actions: <Widget>[
            DsButton(
              key: const Key('optout-confirm'),
              label: 'Keep on my phone',
              height: 52,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
            DsButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.of(ctx).pop(false)),
          ],
          children: <Widget>[
            const DsBullets(ProcessingCopy.optOutPoints),
            CircleNote(ProcessingCopy.optOutAfter, color: DsColors.of(ctx).textSecondary),
            DsCheckRow(
              key: const Key('optout-delete-copies'),
              value: del,
              onChanged: (bool v) => set(() => del = v),
              label: ProcessingCopy.deleteCopiesLabel,
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _run(() => _c.setMyLane(widget.circle.id, E2ee.linePhone, deleteCopies: del), 'Your data now stays on your phone');
  }

  Future<void> _optIn() async {
    final ProcessingSnapshot s = _s!;
    final String? fp = s.serverKeyFingerprint;
    if (fp == null) return;
    final bool ok = await showDsDialog<bool>(
          context,
          builder: (BuildContext ctx) {
            final DsColors c = DsColors.of(ctx);
            return DsDialog(
              title: ProcessingCopy.optInTitle,
              actionsGap: AppSpace.s10,
              actions: <Widget>[
                DsButton(label: 'Allow', height: 52, onPressed: () => Navigator.of(ctx).pop(true)),
                DsButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.of(ctx).pop(false)),
              ],
              children: <Widget>[
                Text(ProcessingCopy.optInLead, style: AppType.text.copyWith(fontWeight: FontWeight.w600, color: c.text)),
                Text(ProcessingCopy.optInGives, style: AppType.text.copyWith(color: c.textSecondary)),
                const DsNotice(
                  tone: DsNoticeTone.warning,
                  icon: OrbIcons.warningPlain,
                  lineHeight: 19 / 13,
                  message: ProcessingCopy.operatorCanRead,
                ),
                Text(ProcessingCopy.optInBack, style: AppType.text.copyWith(color: c.textSecondary)),
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.xs),
                  child: DigitBlock(
                    digits: s.serverKeyDigits ?? '',
                    label: 'Server key ${s.serverKeyShort}. Compare it with the one your admin or server operator sees.',
                    copyLabel: null,
                  ),
                ),
              ],
            );
          },
        ) ==
        true;
    if (!ok) return;
    await _run(() => _c.setMyLane(widget.circle.id, E2ee.lineServer, confirmServerFingerprintHex: fp), 'You allowed server processing');
  }

  Future<void> _chooseUndecided(int lane) => lane == E2ee.lineServer ? _optIn() : _optOut();

  Future<void> _delete({required bool whole}) async {
    final bool ok = await showDsConfirm(context,
        title: whole ? 'Delete all server copies of this circle?' : 'Delete my copies from the server?',
        message: 'The server deletes the readable positions it holds for ${whole ? 'every member of this circle' : 'you'}. '
            'Sealed data other members still need is not touched. Backups and anything already exported cannot be deleted.',
        confirmLabel: 'Delete copies',
        destructive: true);
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final int n = await _c.deleteCopies(widget.circle.id, wholeCircle: whole);
      _say('Deleted $n server copies');
    } catch (e) {
      _say(processingErrorText(e, step: 'The copies could not be deleted.').message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------------ build

  /// Members who are not on the server and why, for a circle admin. When the admin requires server processing nobody has
  /// to be asked: those members are "catching up" (their phone signs by itself). Otherwise only those someone can still do
  /// something about (not chosen yet, or an app that is too old); a member who chose the phone has the badge.
  static bool _notYet(ProcessingSnapshot s, ProcessingMember m) =>
      !m.serverAssisted && (s.required || !m.verified || s.notReady.contains(m.name));

  Future<void> _copyText(String text, String done) async {
    await Clipboard.setData(ClipboardData(text: text));
    _say(done);
  }

  @override
  Widget build(BuildContext context) {
    final bool failed = !_loading && _error != null && _s == null;
    return DsScreen(
      title: 'Server processing',
      onRefresh: _loading || failed ? null : () => _load(force: true),
      body: failed
          ? DsErrorState(
              key: const Key('proc-load-error'),
              icon: _error!.icon,
              title: _error!.title,
              message: _error!.message,
              onRetry: () => _load(force: true))
          : null,
      children: _loading ? const <Widget>[DsSkeletonList(rows: 6)] : (failed ? const <Widget>[] : _page(_s!)),
    );
  }

  List<Widget> _page(ProcessingSnapshot s) {
    if (!s.isPrivate) {
      return <Widget>[
        ProcessingNote(
            noteKey: const Key('proc-not-private'),
            icon: OrbIcons.info,
            title: widget.circle.name,
            text: 'This is a normal circle, not a private circle. Your position is sent to the server in readable form. '
                'Turn on "Private circle" in the circle settings (admins only) to use end-to-end encryption.'),
      ];
    }
    final DsColors c = DsColors.of(context);
    final bool manage = s.iAmAdmin && s.assistOn && !s.legacy;
    final bool remind = manage && !s.required && s.members.any((ProcessingMember m) => _notYet(s, m));
    final List<Widget> mine = _myChoice(s, s.me);
    return <Widget>[
      _statusCard(s),
      if (s.problem != null)
        ProcessingNote(noteKey: const Key('proc-problem'), icon: OrbIcons.warningPlain, color: AppColors.statusOrange, text: s.problem!),
      if (s.legacy) _legacyCard(s),
      if (s.optOutPendingSince != null)
        const ProcessingNote(
            noteKey: Key('proc-optout-pending'),
            icon: OrbIcons.warningPlain,
            color: AppColors.statusOrange,
            text: 'Not yet confirmed: the server still has your previous choice. Your phone already seals for phones only and keeps '
                'trying to tell the server. Until it is confirmed, the server may still treat you as allowing it.'),
      if (s.undeliveredCount > 0)
        ProcessingNote(
            noteKey: const Key('proc-undelivered'),
            icon: OrbIcons.warningPlain,
            color: AppColors.statusRed,
            text: '${s.undeliveredCount} ${s.undeliveredCount == 1 ? 'item was' : 'items were'} not delivered to this circle'
                '${s.undeliveredCode == 'required_server' ? ' because your family admin requires server processing and the server did not accept this phone\'s choice (not signed yet, out of date after a server key change, or an admin phone has to sign the circle policy again)' : ''}. '
                '${s.undeliveredCode == 'required_server' ? 'This phone signs its choice by itself and sends what is waiting; if that does not happen, update the app or ask an admin.' : 'They are not kept. New positions are sent normally.'}'),
      if (s.required && s.members.any((ProcessingMember m) => m.isChild))
        const ProcessingNote(
            noteKey: Key('proc-child-note'),
            icon: OrbIcons.info,
            text: 'This circle requires server processing and the rule applies to child accounts too. A child\'s phone switches '
                'over by itself, like everyone else\'s.'),
      if (s.status == LaneStatus.verificationFailed)
        const ProcessingNote(
            noteKey: Key('proc-verification-failed'),
            icon: OrbIcons.warningPlain,
            color: AppColors.statusRed,
            text: 'The key log or the processing records did not verify. Your phone treats this circle as phone only until they do.'),
      if (mine.isNotEmpty) ...<Widget>[
        ...circleSection('My data'),
        ...mine,
      ],
      ...circleSection('Circle setting'),
      DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
        DsListRow(
          key: const Key('proc-open-policy'),
          leading: circleTile(context, OrbIcons.gear),
          title: _policyTitle(s),
          subtitle: s.iAmAdmin ? 'Change the circle setting' : 'View only',
          chevron: true,
          onTap: () async {
            await Navigator.of(context).push<void>(MaterialPageRoute<void>(
                builder: (_) => ProcessingPolicyScreen(circle: widget.circle, controller: _c)));
            if (mounted) _load(force: true);
          },
        ),
      ]),
      if (!s.iAmAdmin) const CircleNote(ProcessingCopy.adminOnly, key: Key('proc-admin-only')),
      ...circleSection('Members'),
      DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
        for (final ProcessingMember m in s.members) _memberRow(s, m, manage: manage),
        if (remind)
          DsListRow(
            key: const Key('remind-copy'),
            leading: circleTile(context, OrbIcons.copySquare),
            title: 'Copy a message to send them',
            subtitle: 'Asks them to open the app once',
            onTap: () => _copyText(remindMessageText, 'Message copied. Paste it in a chat.'),
          ),
      ]),
      if (s.viewers.isNotEmpty && !s.legacy) ...<Widget>[
        ...circleSection('Viewers and bridges'),
        DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
          for (final ProcessingViewer v in s.viewers)
            DsListRow(
              key: Key('viewer-${v.ownerName}-${v.kind}'),
              leading: circleTile(context, v.kind == 'web' ? OrbIcons.globe : OrbIcons.server),
              title: v.kind == 'web' ? '${v.ownerName} has a web viewer' : '${v.ownerName} has a bridge',
              subtitle: v.kind == 'web'
                  ? 'May also read phone-only members, if it was given the circle key'
                  : 'Reads only members who allowed the server',
              trailing: CircleRowInfo(
                title: v.kind == 'web' ? 'Web viewer' : 'Bridge',
                body: v.kind == 'web'
                    ? 'If ${v.ownerName} gave it this circle\'s key, it can read everyone ${v.ownerName} can read, including members who keep data on their phone.'
                    : 'A bridge (for example Dawarich) gets only the server key here: it reads members who allowed server processing, not phone-only members.',
              ),
            ),
        ]),
      ],
      if (s.assistOn || s.serverCount > 0) ...<Widget>[
        ...circleSection('Copies on the server'),
        DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
          DsListRow(
            key: const Key('delete-mine'),
            leading: circleTile(context, OrbIcons.trashWide),
            title: 'Delete my copies',
            subtitle: 'They stay until you delete them. Backups and exports cannot be deleted.',
            onTap: _busy ? null : () => _delete(whole: false),
          ),
          if (s.iAmAdmin)
            Builder(
              builder: (BuildContext context) => DsRowScope(
                // The light red words of a delete row, on the normal card.
                inset: DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg,
                metrics: DsRowMetrics.roomy,
                danger: true,
                child: DsListRow(
                  key: const Key('delete-all'),
                  leading: DsListRow.compactFor(context)
                      ? null
                      : DsIconTile(OrbIcons.trashWide, fill: c.dangerSoft, color: c.dangerText),
                  title: 'Delete all copies of this circle',
                  subtitle: 'For every member',
                  subtitleColor: c.muted,
                  onTap: _busy ? null : () => _delete(whole: true),
                ),
              ),
            ),
        ]),
      ],
      const ProcessingNote(
        noteKey: Key('proc-footnote'),
        icon: OrbIcons.info,
        title: 'What the server can still see',
        text: '${ProcessingCopy.operatorCanRead} Opting out protects what your location and trips say. It does not hide that you are '
            'a member, when your phone connects or roughly how much it uploads. This setting is for this circle only: a normal '
            'circle still sends your position to the server.',
      ),
    ];
  }

  Widget _memberRow(ProcessingSnapshot s, ProcessingMember m, {required bool manage}) {
    final bool catchingUp = s.required && !m.serverAssisted;
    // The lane is a badge on the right; on a narrow screen or at large text a badge would be cut off, so it becomes the
    // first part of the second line instead.
    final bool asText = DsListRow.compactFor(context);
    final String? lane = s.unconfirmed || s.legacy
        ? null
        : (catchingUp ? ProcessingCopy.catchingUp : laneLabel(m.serverAssisted));
    final bool notYet = manage && !s.unconfirmed && _notYet(s, m);
    final String? why = s.unconfirmed
        ? 'Not confirmed right now'
        : s.legacy
            ? 'Old mode: the server may read it'
            : !notYet
                ? null
                : s.notReady.contains(m.name)
                    ? 'Needs to update the app first'
                    : (catchingUp ? 'Phone is switching over' : 'Has not chosen yet');
    final String subtitle = dsMeta(<String?>[asText ? lane : null, why]);
    final String? info = s.unconfirmed
        ? null
        : s.legacy
            ? (m.isChild ? 'Child account. Old mode: the server may read it if everyone allowed it.' : 'Old mode: the server may read this circle if everyone allowed it.')
            : (catchingUp ? ProcessingCopy.catchingUpInfo : null);
    final bool bell = notYet && !s.required && !m.isMe && !m.verified;
    final Widget? badge = asText || lane == null ? null : (catchingUp ? const CatchingUpChip() : LaneChip(server: m.serverAssisted));
    return DsListRow(
      key: Key('member-${m.userId}'),
      leading: CirclePersonAvatar(id: m.userId, name: m.name, you: m.isMe),
      title: m.isMe ? '${m.name} (you)' : m.name,
      subtitleWidget: subtitle.isEmpty
          ? null
          : CircleNote(subtitle,
              line: 18, key: notYet ? Key('${catchingUp ? 'catching-up' : 'not-on-server'}-${m.userId}') : null),
      info: info,
      infoTitle: m.name,
      trailing: !bell
          ? badge
          : Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
              if (badge != null) ...<Widget>[Flexible(child: badge), const SizedBox(width: AppSpace.md)],
              CircleSquareButton(
                key: Key('remind-${m.userId}'),
                icon: OrbIcons.bell,
                tooltip: 'Copy a reminder for ${m.name}',
                onPressed: () => _copyText(
                  'Hi ${m.name}, please open Orbitly > Settings > Server processing and choose how our circle "${widget.circle.name}" should handle your data.',
                  'Reminder copied. Paste it in a message.',
                ),
              ),
            ]),
    );
  }

  /// What the circle setting is, as the row's title (the state itself, not a label for a page).
  String _policyTitle(ProcessingSnapshot s) {
    if (s.legacy) return 'Old trusted-server mode';
    if (!s.assistOn) return 'Server help is off';
    return s.required ? 'Required by the admin' : 'Members may opt out';
  }

  Widget _statusCard(ProcessingSnapshot s) {
    final int n = s.serverCount, all = s.members.length;
    final (IconData icon, DsTileTone tone, String title, String sub, String? more) = s.unconfirmed
        ? (
            OrbIcons.warningPlain,
            DsTileTone.warning,
            'Not confirmed right now',
            'Your position is never sent unencrypted.',
            'Your position is never sent unencrypted. Where the admin requires server processing it waits until this phone has signed.'
          )
        : s.legacy
            ? (
                OrbIcons.server,
                DsTileTone.danger,
                ProcessingCopy.legacyStatusTitle,
                'The server holds the circle key and can read it.',
                ProcessingCopy.legacyStatusBody
              )
            : !s.assistOn
                ? (OrbIcons.phone, DsTileTone.info, 'Phones only', 'The server cannot read this circle.', null)
                : s.required
                    ? (
                        OrbIcons.server,
                        DsTileTone.accent,
                        'Required by the admin ($n of $all on the server)',
                        n == all ? 'Members cannot turn it off.' : 'Some phones have not switched over yet.',
                        n == all
                            ? ProcessingCopy.requireSwitchBody
                            : 'Everyone\'s phone switches over by itself. A phone that has not switched over cannot send positions until it has.'
                      )
                    : (
                        OrbIcons.server,
                        n == 0 ? DsTileTone.neutral : DsTileTone.accent,
                        '${widget.circle.name}: $n of $all members use the server',
                        n == all ? 'Everyone allowed server processing.' : 'Others keep their data on their phone.',
                        null
                      );
    return DsRowGroup(key: const Key('proc-status-card'), metrics: DsRowMetrics.roomy, children: <Widget>[
      DsListRow(
        leading: circleTile(context, icon, tone: tone),
        title: title,
        subtitle: sub,
        trailing: more == null ? null : CircleRowInfo(title: title, body: more),
      ),
    ]);
  }

  Widget _legacyCard(ProcessingSnapshot s) => DsNotice(
        key: const Key('proc-legacy-card'),
        tone: DsNoticeTone.warning,
        icon: OrbIcons.warningPlain,
        lineHeight: 19 / 13,
        title: 'Old trusted-server mode',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('This circle still uses the old setup: the server can read it only while every member has allowed it, and it holds '
                'the circle key. The new setup lets each member choose for themselves.'),
            if (!s.iAmAdmin) ...<Widget>[
              const SizedBox(height: 6),
              const Text('A circle admin can upgrade it. Until then the old rules apply.', key: Key('legacy-member-note')),
            ],
          ],
        ),
        actions: <Widget>[
          if (s.iAmAdmin)
            DsButton(
              key: const Key('legacy-open-upgrade'),
              label: 'Upgrade this circle',
              height: 48,
              onPressed: _busy
                  ? null
                  : () async {
                      await Navigator.of(context).push<void>(MaterialPageRoute<void>(
                          builder: (_) => LegacyUpgradeScreen(circle: widget.circle, controller: _c)));
                      if (mounted) _load(force: true);
                    },
            ),
          DsButton.secondary(
            key: const Key('legacy-open-old'),
            label: 'Old trusted-server settings',
            height: 48,
            onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
                builder: (_) => TrustedServerScreen(circle: widget.circle, service: widget.service))),
          ),
        ],
      );

  List<Widget> _myChoice(ProcessingSnapshot s, ProcessingMember? me) {
    final bool mine = me?.serverAssisted ?? false;
    // Unknown state: no claim about the lane, no control (the note above says what is going on).
    if (s.unconfirmed) return const <Widget>[];
    // Required by the admin: no choice, no dead end. A calm notice; the phone signs by itself.
    if (s.required && !s.legacy) {
      return <Widget>[
        DsRowGroup(key: const Key('proc-required-notice'), metrics: DsRowMetrics.roomy, children: <Widget>[
          DsListRow(
            leading: circleTile(context, OrbIcons.server),
            title: ProcessingCopy.requiredNoticeTitle,
            subtitle: 'Members cannot turn it off.',
            trailing: const CircleRowInfo(title: 'Server processing is required', body: ProcessingCopy.requiredNoticeBody),
          ),
          if (!mine)
            DsListRow(
              key: const Key('proc-required-catching-up'),
              leading: circleTile(context, OrbIcons.sync),
              title: 'Your phone is switching over',
              subtitle: 'Positions may not arrive until then.',
              trailing: const CircleRowInfo(title: 'Your phone is switching over', body: ProcessingCopy.requiredCatchingUp),
            ),
        ]),
      ];
    }
    final bool undecided = s.assistOn && me != null && !me.verified;
    String? why;
    if (!s.assistOn) {
      why = 'Server processing is off for this circle, so your phone does the processing.';
    } else if (s.legacy) {
      why = 'This circle is in the old trusted-server mode. Use the old settings above until an admin upgrades it.';
    } else if (!s.hasServerKey && !mine) {
      why = 'This server has no approved server key for this circle yet, so server processing cannot be chosen.';
    }
    final bool canToggle = why == null && !_busy;
    return <Widget>[
      if (undecided)
        DsCard(
          key: const Key('proc-choose'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: dsSpaced(<Widget>[
              const CircleCardTitle('Choose where your data is processed'),
              CircleNote(
                'Your phone does the work until you choose. The admin suggests '
                '"${s.policy.defaultForNew == E2ee.lineServer ? 'Server processing' : 'Phone only'}", only a suggestion.',
                key: const Key('proc-default-hint'),
              ),
              // Two full-width buttons, one under the other: equal size at every width and text size.
              DsButton(
                key: const Key('choose-server'),
                label: 'Server processing',
                style: DsPillStyle.outlined,
                height: 48,
                onPressed: _busy || !s.hasServerKey ? null : () => _chooseUndecided(E2ee.lineServer),
              ),
              DsButton(
                key: const Key('choose-phone'),
                label: 'Phone only',
                style: DsPillStyle.outlined,
                height: 48,
                onPressed: _busy ? null : () => _chooseUndecided(E2ee.linePhone),
              ),
            ], AppSpace.s10),
          ),
        ),
      DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
        DsToggleRow(
          key: const Key('my-lane-switch'),
          leading: circleTile(context, OrbIcons.phone),
          title: 'Let the server process my data',
          subtitle: why ??
              (mine
                  ? 'On. The server can read your location, trips and driving data. Switch off to keep them on your phone.'
                  : 'Off. Your phone does the processing; end-to-end encryption between phones continues.'),
          value: mine,
          onChanged: canToggle && me != null ? (bool v) => v ? _optIn() : _optOut() : null,
        ),
      ]),
      if (!mine && s.assistOn) const CircleNote(ProcessingCopy.phoneWorkNote, key: Key('proc-phone-note')),
    ];
  }
}
