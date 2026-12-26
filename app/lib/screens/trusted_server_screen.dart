import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../services/api_client.dart';
import '../services/e2ee/e2ee_app.dart';
import '../services/e2ee/e2ee_models.dart';
import '../services/e2ee/e2ee_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'security_widgets.dart';

/// The wording shown wherever a member is asked to let the server read a circle.
/// Honest by design: the server host (and anyone who controls it, its backups
/// and its administrators) CAN read this circle's locations afterwards.
const String kTrustedServerWarning =
    'If you allow this, the Orbitly server can READ the location of every member of this circle, '
    'and it keeps a plaintext copy in its database (map, history, trips, place alerts, Dawarich export). '
    'Anyone who controls the server host, its backups or its database can read that copy. '
    'This is NOT end-to-end encryption against the server any more. It only protects against leaks of '
    'the database or backups of ciphertext, and against the network. Allow it only if you run and trust this server yourself. '
    'The server reads this circle only while EVERY member has allowed it. You can withdraw at any time, '
    'and you can delete the server\'s copies.';

/// Trusted-server mode for one circle: show the server's key, let this member
/// allow or withdraw, share the circle key with the server key once everyone
/// consented, and delete the server's plaintext copies.
class TrustedServerScreen extends StatefulWidget {
  const TrustedServerScreen({super.key, required this.circle, this.service});
  final Circle circle;
  final E2eeService? service;

  @override
  State<TrustedServerScreen> createState() => _TrustedServerScreenState();
}

class _TrustedServerScreenState extends State<TrustedServerScreen> {
  E2eeService get _svc => widget.service ?? E2eeApp.service;
  CircleE2eeState? _state;
  ServerMemberState _ss = ServerMemberState.off;
  DeviceKey? _key;
  Set<String> _ok = <String>{};
  String _me = '';
  bool _loading = true;
  bool _busy = false;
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
      _loading = true;
      _error = null;
      _errorCause = null;
    });
    try {
      final LocalIdentity? id = await _svc.identity();
      final CircleE2eeState st = await _svc.api.circleState(widget.circle.id);
      final ServerMemberState ss = await _svc.api.serverMemberState(widget.circle.id);
      final DeviceKey? key = E2eeService.serverKeyOf(st, ss);
      final Set<String> ok = key == null ? <String>{} : await _svc.verifiedConsentUsers(st, ss, key);
      if (!mounted) return;
      setState(() {
        _state = st;
        _ss = ss;
        _key = key;
        _ok = ok;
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
      final String m = e is StateError ? e.message : errorText(e);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _allow() async {
    final DeviceKey k = _key!;
    final bool ok = await showDsConfirm(context,
        title: 'Let the Orbitly server read "${widget.circle.name}"?',
        message: '$kTrustedServerWarning\n\nServer key: ${k.short}\n${k.digits}',
        confirmLabel: 'I understand: allow the server',
        destructive: true);
    if (ok) await _run(() => _svc.consentToServer(widget.circle.id), 'You allowed the server to read this circle');
  }

  Future<void> _withdraw() async {
    final bool ok = await showDsConfirm(context,
        title: 'Withdraw your consent?',
        message: 'The server stops reading this circle at once, for everyone. A circle admin then publishes a new key '
            'so the server key gets nothing new. Copies the server already made stay until they are deleted.',
        confirmLabel: 'Withdraw',
        destructive: true);
    if (ok) await _run(() => _svc.withdrawServerConsent(widget.circle.id), 'Consent withdrawn');
  }

  Future<void> _purge({required bool whole}) async {
    final bool ok = await showDsConfirm(context,
        title: whole ? 'Delete all server copies of this circle?' : 'Delete the server\'s copies of your positions?',
        message: 'The server deletes the plaintext positions it decrypted from this circle'
            '${whole ? ' for all members' : ' for you'}. Sealed (encrypted) data and positions of your other circles are not touched.',
        confirmLabel: 'Delete copies',
        destructive: true);
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final int n = await _svc.purgeServerCopies(widget.circle.id, wholeCircle: whole);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Deleted $n server copies')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool ready = !_loading && _error == null;
    return DsScreen(
      title: 'Old trusted-server mode',
      backSize: 46,
      topGap: AppSpace.lg,
      onRefresh: ready ? _load : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? (_errorCause != null
                  ? LoadStateView.forError(_errorCause!, onRetry: _load)
                  : LoadStateView(error: _error, offline: false, onRetry: _load))
              : null,
      children: ready ? _content() : const <Widget>[],
    );
  }

  List<Widget> _content() {
    final CircleE2eeState st = _state!;
    final bool admin = widget.circle.isAdmin;
    final List<String> need = E2eeService.membersNeedingConsent(st);
    final bool allOk = need.isNotEmpty && need.every(_ok.contains);
    final bool mine = _ok.contains(_me);
    final bool reads = _ss.serverMember && allOk;
    final DeviceKey? key = _key;
    final int allowed = need.where(_ok.contains).length;
    final bool ready = st.isPrivate && _ss.enabled && key != null;
    final DsColors c = DsColors.of(context);
    return <Widget>[
      const DsTitle('Orbitly server as a circle member', style: AppType.heading),
      const DsParagraph(
        'Optional, off by default. It makes this circle readable by your own server again so the admin map, history, '
        'Dawarich sync and place alerts work.',
        small: true,
      ),
      _statusCard(st, key, need, allowed, reads),
      const _Meaning(key: Key('server-warning')),
      if (!st.isPrivate)
        const DsParagraph('This circle is not a Private circle.', key: Key('server-not-private'), small: true)
      else if (!_ss.enabled)
        _enrollSteps(
          const Key('server-disabled'),
          'This server is not set up to be a circle member (the default). If you own the server you can enable it:',
          showToken: true,
        )
      else if (key == null)
        _enrollSteps(
          const Key('server-no-key'),
          'No approved server key yet. If you own the server, enroll it and approve it from this phone:',
          showToken: false,
        )
      else ...<Widget>[
        const DsSectionHeader('Server key'),
        _keyCard(key),
        const DsGap(AppSpace.lg),
        Text(
          '$allowed of ${need.length} ${need.length == 1 ? 'member' : 'members'} ${allowed == 1 ? 'has' : 'have'} allowed it',
          key: const Key('server-consent-count'),
          style: AppType.text.copyWith(height: AppType.normalLine, fontWeight: FontWeight.w700, color: c.text),
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: LinearProgressIndicator(
            key: const Key('server-progress'),
            minHeight: 6,
            value: need.isEmpty ? 0 : allowed / need.length,
          ),
        ),
        DsRowGroup(metrics: DsRowMetrics.plain, children: <Widget>[
          for (final CircleE2eeMember m in st.members)
            if (need.contains(m.userId))
              _MemberRow(key: Key('consent-${m.userId}'), member: m, you: m.userId == _me, allowed: _ok.contains(m.userId)),
        ]),
        if (!mine)
          DsButton(
            key: const Key('server-allow'),
            label: 'Allow the server to read this circle',
            style: DsPillStyle.warning,
            borderColor: c.warningAccent.withValues(alpha: 0.5),
            onPressed: _busy ? null : _allow,
          )
        else
          const DsParagraph(
            'You allowed it. The server reads this circle only once every member has.',
            key: Key('server-you-allowed'),
          ),
        if (allOk && !_ss.wrapped)
          const DsParagraph(
            'Everyone allowed it, but this phone no longer gives the server the circle key. Ask a circle admin to upgrade this '
            'circle (Server processing > Upgrade this circle): then each member decides for their own data.',
            key: Key('server-use-upgrade'),
            small: true,
          ),
      ],
      if (ready) ...<Widget>[
        const DsGap(AppSpace.xxl),
        const DsSectionHeader('Withdraw or delete', padding: EdgeInsets.zero),
        const DsParagraph(
          'Withdrawing stops the server reading this circle at once. While it reads, the server stores plaintext '
          'positions; delete them here at any time, for example after withdrawing or revoking the server key. '
          'Each action asks you to confirm.',
          small: true,
        ),
        if (mine)
          DsButton.secondary(key: const Key('server-withdraw'), label: 'Withdraw my consent', onPressed: _busy ? null : _withdraw),
        DsButton.secondary(
          key: const Key('server-purge-mine'),
          label: 'Delete my copies',
          onPressed: _busy ? null : () => _purge(whole: false),
        ),
        if (admin)
          DsButton(
            key: const Key('server-purge-all'),
            label: 'Delete all copies of this circle',
            style: DsPillStyle.danger,
            height: 52,
            weight: FontWeight.w600,
            onPressed: _busy ? null : () => _purge(whole: true),
          ),
      ],
    ];
  }

  Widget _keyCard(DeviceKey key) {
    final DsColors c = DsColors.of(context);
    final List<String> g = key.digits.split(' ');
    final String rows = <String>[
      for (int i = 0; i < g.length; i += 4) g.sublist(i, i + 4 > g.length ? g.length : i + 4).join(' ')
    ].join('\n');
    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.s14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            key.label.isEmpty ? 'Orbitly server' : key.label,
            key: const Key('server-name'),
            style: AppType.body.copyWith(height: AppType.normalLine, color: c.text),
          ),
          const SizedBox(height: AppSpace.xxs),
          Text(
            'Key: ${key.short}',
            key: const Key('server-short'),
            style: AppType.label.copyWith(height: AppType.normalLine, fontWeight: FontWeight.w700, color: c.text),
          ),
          const SizedBox(height: AppSpace.s10),
          Semantics(
            label: 'Server key digits: ${g.join(', ')}',
            child: ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: SelectableText(rows, style: AppType.mono.copyWith(fontSize: 14, height: 1.8, color: c.text)),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.s10),
          DsButton.small(
            label: 'Copy fingerprint',
            padding: AppSpace.lg,
            onPressed: () => copyWithNote(context, key.digits, 'Fingerprint'),
          ),
          const SizedBox(height: AppSpace.s10),
          Text(
            'Compare this key with the one printed on the server by the enroll command (or "status"). '
            'If it differs, do not allow it.',
            key: const Key('server-compare'),
            style: AppType.helper.copyWith(height: 1.5, color: c.muted),
          ),
        ],
      ),
    );
  }

  Widget _statusCard(CircleE2eeState st, DeviceKey? key, List<String> need, int allowed, bool reads) {
    final DsColors c = DsColors.of(context);
    final (Color, Color, Color, Color, Color) off = (c.card, c.border, c.muted, c.text, c.textSecondary);
    final (Color, Color, Color, Color, Color) wait = (c.warningSoft, c.warningBorder, c.warningAccent, c.warningText, c.warningText);
    final (Color, Color, Color, Color, Color) on = (c.dangerSoft, c.dangerBorder, c.dangerAccent, c.dangerText, c.dangerText);
    final (IconData icon, (Color, Color, Color, Color, Color) colors, String title, String sub) = !st.isPrivate || !_ss.enabled
        ? (OrbIcons.power, off, 'Off', 'The server cannot read this circle')
        : key == null
            ? (OrbIcons.hourglass, wait, 'Waiting for enrolment', 'The server has no approved key yet')
            : reads
                ? (OrbIcons.eye, on, 'Active', 'Server can read this circle')
                : (
                    OrbIcons.hourglass,
                    wait,
                    need.length - allowed == 1 ? 'Waiting for 1 member' : 'Waiting for ${need.length - allowed} members',
                    'The server cannot read this circle yet'
                  );
    final (Color fill, Color line, Color accent, Color head, Color body) = colors;
    return Semantics(
      container: true,
      label: 'Status: $title. $sub',
      child: Container(
        key: const Key('server-status-card'),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.s14),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: line),
        ),
        child: Row(children: <Widget>[
          Icon(icon, size: 26, color: accent),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(title, style: AppType.headline.copyWith(height: AppType.normalLine, color: head)),
              Text(sub, key: const Key('server-state'), style: AppType.secondary.copyWith(height: AppType.normalLine, color: body)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _enrollSteps(Key key, String intro, {required bool showToken}) {
    final DsColors c = DsColors.of(context);
    const String tokenCmd = 'export E2EE_SERVER_INGEST_TOKEN=\$(openssl rand -hex 32)   # put it in .env';
    const String enrollCmd = 'docker compose --profile e2ee-server run --rm -T e2ee-server-device enroll --kind server '
        '--server http://api:8080 --email you@example.org < password.txt';
    Widget cmd(String text, String what) => Padding(
          padding: const EdgeInsets.only(top: AppSpace.sm),
          child: DsWell(
            padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.md, AppSpace.xs, 0, AppSpace.xs),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
                  child: SelectableText(text, style: AppType.mono.copyWith(fontSize: 11, height: 1.7, color: c.textSecondary)),
                ),
              ),
              DsIconButton(
                plain: true,
                icon: OrbIcons.copy,
                iconSize: 18,
                tooltip: 'Copy $what',
                onPressed: () => copyWithNote(context, text, what),
              ),
            ]),
          ),
        );
    Widget step(int n, String t, {Widget? extra}) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Container(
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            alignment: Alignment.center,
            width: MediaQuery.textScalerOf(context).scale(24),
            height: MediaQuery.textScalerOf(context).scale(24),
            decoration: BoxDecoration(color: c.selected, shape: BoxShape.circle),
            child: Text('$n', style: AppType.helper.copyWith(height: 1, fontWeight: FontWeight.w700, color: c.text)),
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(t, style: AppType.text.copyWith(color: c.text)),
              if (extra != null) extra,
            ]),
          ),
        ]);
    return DsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: dsSpaced(<Widget>[
          DsParagraph(intro, key: key, small: true),
          if (showToken) step(1, 'Set E2EE_SERVER_INGEST_TOKEN on the server (at least 32 characters).', extra: cmd(tokenCmd, 'token command')),
          step(showToken ? 2 : 1, 'Run the enroll command. It prints the server key name, fingerprint and a request code.', extra: cmd(enrollCmd, 'enroll command')),
          step(showToken ? 3 : 2, 'Approve the request code on this phone under "Approve a viewer or bridge", then run enroll with --approval.'),
          step(showToken ? 4 : 3, 'Come back here and compare the fingerprint with the one the command printed.'),
        ], AppSpace.s14),
      ),
    );
  }
}

/// One member and whether they allowed it. Its two lines may wrap to three within the 60 dp.
class _MemberRow extends StatelessWidget {
  const _MemberRow({super.key, required this.member, required this.you, required this.allowed});

  final CircleE2eeMember member;
  final bool you;
  final bool allowed;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return MergeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: EdgeInsets.symmetric(horizontal: DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg, vertical: AppSpace.xs),
        child: Row(
          children: <Widget>[
            DsAvatar(name: member.name, id: member.userId, you: you, size: 40),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    you ? '${member.name} (you)' : member.name,
                    style: AppType.body.copyWith(height: AppType.normalLine, color: c.text),
                  ),
                  Text(
                    allowed ? 'Allowed (signature checked on this phone)' : 'Has not allowed it',
                    style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.md),
            allowed
                ? Icon(OrbIcons.checkW24, size: 20, color: c.accentInk)
                : Icon(OrbIcons.hourglass, size: 20, color: c.warningAccent),
          ],
        ),
      ),
    );
  }
}

/// "What this means": the short facts, with the full warning behind "Read details".
class _Meaning extends StatefulWidget {
  const _Meaning({super.key});

  @override
  State<_Meaning> createState() => _MeaningState();
}

class _MeaningState extends State<_Meaning> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    Widget fact(IconData icon, String text, {bool strong = false}) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(icon, size: 18, color: strong ? c.dangerText : c.textSecondary),
            const SizedBox(width: AppSpace.s10),
            Expanded(
              child: Para(
                text,
                style: AppType.secondary.copyWith(
                  height: 1.5,
                  fontWeight: strong ? FontWeight.w700 : null,
                  color: strong ? c.dangerText : c.textSecondary,
                ),
              ),
            ),
          ],
        );
    return DsCard(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.s14, AppSpace.lg, AppSpace.xxs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: dsSpaced(<Widget>[
          Text('What this means', style: AppType.label.copyWith(height: AppType.normalLine, color: c.muted)),
          fact(OrbIcons.eye, 'The server can read every member\'s location.', strong: true),
          fact(OrbIcons.database, 'It keeps a plaintext copy in its database.'),
          fact(OrbIcons.lockTall, 'This is no longer end-to-end encryption against the server.'),
          fact(OrbIcons.people, 'It reads a circle only while every member has allowed it.'),
          fact(OrbIcons.undo, 'You can withdraw and delete the copies at any time.'),
          DsTapTarget(
            child: Semantics(
              button: true,
              expanded: _open,
              child: InkWell(
                key: const Key('server-details'),
                onTap: () => setState(() => _open = !_open),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: c.divider))),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'Read details',
                          style: AppType.text.copyWith(height: AppType.normalLine, fontWeight: FontWeight.w600, color: c.text),
                        ),
                      ),
                      Icon(_open ? OrbIcons.chevronUp : OrbIcons.chevronDownW20, size: 16, color: c.faint),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.md),
              child: DsParagraph(kTrustedServerWarning, small: true, color: c.textSecondary),
            ),
        ], AppSpace.s10),
      ),
    );
  }
}
