import 'dart:async';

import 'package:flutter/material.dart';

import '../services/circle_service.dart';
import '../services/join_service.dart';
import '../services/e2ee/e2ee_app.dart';
import '../services/invite_link.dart';
import '../services/pending_invite.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';

/// The join-a-circle flow, reached from the map's `+` action sheet, the
/// family switcher's `+` chip, and onboarding.
///
/// Accepts an alphanumeric invite code and validates it against the server —
/// an invalid/unknown code shows a clear error (no false success).
class JoinCircleScreen extends StatefulWidget {
  const JoinCircleScreen({
    super.key,
    this.onDone,
    this.step,
    this.totalSteps = 4,
    this.initialCode,
    this.previewLoader,
  });

  /// Injected in tests; defaults to `GET /invites/{code}/preview`.
  final Future<InvitePreview?> Function(String code)? previewLoader;

  /// Pre-fills the code field (from an invite link or QR code).
  final String? initialCode;

  /// When provided, called instead of popping on "Done" (used by onboarding
  /// so joining lands on the map).
  final VoidCallback? onDone;

  /// Onboarding step number (4 of 4). Null when reached outside onboarding.
  final int? step;

  /// Total onboarding steps for the join path (4: sign-up → permissions →
  /// create-or-join → join). The join path is shorter than the create path
  /// (6 steps), so the indicator must not claim "of 6" and then skip 5–6.
  final int totalSteps;

  @override
  State<JoinCircleScreen> createState() => _JoinCircleScreenState();
}

class _JoinCircleScreenState extends State<JoinCircleScreen> {
  final TextEditingController _code = TextEditingController();
  String? _error;
  JoinOutcome? _joined;
  bool _submitting = false;

  /// Whether the inviter's key from the link is among the keys of the circle (null: no key in the link, or not checked).
  bool? _inviterMatches;

  @override
  void initState() {
    super.initState();
    _code.text = widget.initialCode ?? PendingInvite.code ?? '';
    _schedulePreview(immediate: true);
  }

  InvitePreview? _preview;
  Timer? _debounce;
  int _previewSeq = 0;

  void _schedulePreview({bool immediate = false}) {
    _debounce?.cancel();
    final String code = _code.text.trim();
    if (code.length < 4) {
      if (_preview != null) setState(() => _preview = null);
      return;
    }
    _debounce = Timer(immediate ? Duration.zero : const Duration(milliseconds: 500), () async {
      final int seq = ++_previewSeq;
      InvitePreview? p;
      try {
        p = await (widget.previewLoader ?? JoinService.preview)(code);
      } catch (_) {}
      if (mounted && seq == _previewSeq) setState(() => _preview = p);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final String code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter your invite code');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final JoinOutcome outcome = await JoinService.join(code);
      if (!mounted) return;
      final InviteLink? link = PendingInvite.current.value;
      await InviteAnchor.save(link?.fingerprint);
      PendingInvite.clear();
      if (link?.fingerprint != null && link?.circleId != null) {
        _inviterMatches = await InviteAnchor.check(<String>[link!.circleId!]).timeout(const Duration(seconds: 8), onTimeout: () => null);
      }
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _joined = outcome;
      });
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      final String message = describeCircleError(e).message;
      setState(() {
        _submitting = false;
        _error = message.isEmpty ? message : '${message[0].toUpperCase()}${message.substring(1)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final int? total = widget.step == null ? null : widget.totalSteps;
    final JoinOutcome? joined = _joined;
    if (joined != null) {
      return DsScreen(
        title: 'Join a circle',
        showBack: false,
        step: widget.step,
        totalSteps: total,
        actions: <Widget>[
          DsButton(
            label: 'Done',
            onPressed: () {
              if (widget.onDone != null) {
                widget.onDone!();
              } else {
                Navigator.of(context).pop(true);
              }
            },
          ),
        ],
        children: <Widget>[
          joined == JoinOutcome.alreadyMember
              ? const DoneBlock(title: 'Already joined', message: 'You are already a member of this circle.')
              : const DoneBlock(title: 'Circle joined', message: 'You are now a member of this circle.'),
          if (_inviterMatches == false)
            const DsNotice(
              key: Key('join-inviter-mismatch'),
              tone: DsNoticeTone.danger,
              strong: true,
              icon: OrbIcons.warningPlain,
              lineHeight: 19 / 13,
              title: 'The key of the person who invited you was not found',
              message: 'The server shows other keys in this circle than the one in your invite. The person may have set up a new '
                  'phone since. Compare safety numbers with them in person before you trust this circle.',
            )
          else if (_inviterMatches == null && (_preview?.isPrivate ?? false))
            const DsNotice(
              key: Key('join-inviter-unverified'),
              tone: DsNoticeTone.warning,
              icon: OrbIcons.warningPlain,
              lineHeight: 19 / 13,
              message: 'The keys of this circle are not verified yet. Compare safety numbers with the person who invited you: '
                  'circle settings, Encryption, then their name.',
            ),
        ],
      );
    }
    return DsScreen(
      title: 'Join a circle',
      backSize: 46,
      step: widget.step,
      totalSteps: total,
      topGap: 20,
      actions: <Widget>[
        DsBusyButton(label: 'Join', busy: _submitting, onPressed: _join),
      ],
      children: <Widget>[
        const DsTitle('Enter your invite code'),
        const DsParagraph('Ask a family member for the invite code to join their family.'),
        DsTextField(
          controller: _code,
          autofocus: true,
          keyboardType: TextInputType.text,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _join(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
            _schedulePreview();
          },
          label: 'Invite code',
          hint: 'e.g. AB12CD34',
          style: const TextStyle(
            fontSize: 20,
            height: 1,
            fontWeight: FontWeight.w700,
            letterSpacing: 4,
            leadingDistribution: TextLeadingDistribution.even,
          ),
        ),
        if (_error != null) ErrorMessage(_error!),
        _setupNote(),
      ],
    );
  }

  /// An honest note about how the circle behind the code processes data. Without a
  /// preview (unknown code, offline, old server) the generic note stays.
  Widget _setupNote() {
    final InvitePreview? p = _preview;
    final (bool warn, String? title, String text) = switch (p) {
      null => (
          false,
          null,
          'If the circle is a Private circle, its admin may allow server processing. You then choose for your own data '
              'after joining, and the safe choice (Phone only) is equal to the other. Some circles require server processing: '
              'your phone then switches over by itself when you join, with no question, and members cannot turn it off. '
              'If you do not want that, do not join. The server operator can read the data of members who use it.',
        ),
      InvitePreview(isPrivate: false) => (
          false,
          'Normal circle',
          'This is a normal circle, not a Private circle: your position is sent to the server in readable form.',
        ),
      InvitePreview(legacy: true) => (
          true,
          'Private circle in the OLD trusted-server mode',
          'The server holds the circle key and can read this circle, and it keeps readable '
              'copies, while every member has allowed it. This is not end-to-end encryption against the server. An admin can upgrade the circle '
              'so that each member decides for themselves.',
        ),
      InvitePreview(serverAssist: false) => (
          false,
          'Private circle. Server processing: off.',
          'Your phone does the processing and the server cannot read your location.',
        ),
      InvitePreview(required: true) => (
          true,
          'Private circle. Server processing: required.',
          'The family admin requires it, so your phone switches over by itself as '
              'soon as you join: you are not asked and members cannot turn it off. The server can then read your location, trips and '
              'driving data. If you do not want that, do not join this circle. Anyone who runs or backs up this server can read '
              'the data of members who use it.',
        ),
      InvitePreview(autoApply: true) => (
          false,
          'Private circle',
          'This circle uses the server by default; you can opt out. When you open the app after joining, your phone turns on '
              'server processing for you, so maps, history and driving reports work, and you see a notice. One tap on "Keep on my phone" '
              'switches it off and deletes what the server holds of yours. Anyone who runs or backs up this server can read the data of '
              'members who use it.',
        ),
      InvitePreview() => (
          false,
          'Private circle. Server processing: on, you choose.',
          'After joining you decide for your own data; '
              '"${p.defaultServer ? 'Server processing' : 'Phone only'}" is suggested, but nothing is shared with the server unless you confirm it. '
              'Anyone who runs or backs up this server can read the data of members who allow it.',
        ),
    };
    return DsNotice(
      key: const Key('join-processing-note'),
      tone: warn ? DsNoticeTone.warning : DsNoticeTone.info,
      icon: warn ? OrbIcons.warningSlim : null,
      title: title,
      message: text,
      titleGap: 4,
    );
  }
}
