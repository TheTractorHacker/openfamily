import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services/e2ee/e2ee_app.dart';
import '../services/e2ee/e2ee_crypto.dart';
import '../services/e2ee/e2ee_models.dart';
import '../services/e2ee/e2ee_service.dart';
import '../services/e2ee/e2ee_trust.dart';
import '../theme/app_theme.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';
import 'encryption_widgets.dart' show formatDate;
import 'security_widgets.dart';

/// Safety number with one person, the local "Verified" state and a key-change
/// warning. Verification is stored only on this phone.
class MemberSafetyScreen extends StatefulWidget {
  const MemberSafetyScreen({super.key, required this.userId, required this.name, this.service, this.ownerApprovedDeviceIds = const <String>{}});
  final String userId;
  final String name;
  final E2eeService? service;

  /// Keys the circle reports as approved by their owner without a second admin.
  final Set<String> ownerApprovedDeviceIds;

  @override
  State<MemberSafetyScreen> createState() => _MemberSafetyScreenState();
}

class _MemberSafetyScreenState extends State<MemberSafetyScreen> {
  E2eeService get _svc => widget.service ?? E2eeApp.service;
  String? _number;
  List<DeviceKey> _theirs = <DeviceKey>[];
  Set<String> _ownerApproved = <String>{};
  TrustAssessment? _trust;
  String? _error;

  /// What failed, so the error state can name the cause (see describeError).
  Object? _errorCause;
  bool _loading = true;
  final TextEditingController _typed = TextEditingController();
  bool? _typedMatches;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _errorCause = null;
    });
    try {
      final r = await _svc.safetyWith(widget.userId);
      final Set<String> owner = <String>{...widget.ownerApprovedDeviceIds, ...(await _svc.trust.ownerApprovedKeys()).keys};
      if (!mounted) return;
      setState(() {
        _ownerApproved = owner;
        _number = r.number;
        _theirs = r.theirs;
        _trust = r.trust;
        _loading = false;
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

  void _compare() {
    final String typed = _typed.text.replaceAll(RegExp(r'[^0-9]'), '');
    final String mine = (_number ?? '').replaceAll(' ', '');
    setState(() => _typedMatches = typed.length == mine.length && E2ee.constEq(typed.codeUnits, mine.codeUnits));
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _number ?? ''));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
  }

  @override
  Widget build(BuildContext context) {
    return DsScreen(
      title: 'Verify ${widget.name}',
      backSize: 46,
      children: _loading
          ? <Widget>[
              Semantics(label: 'Loading keys', child: const DsSkeletonList(rows: 4, avatar: false)),
            ]
          : _error != null
              ? <Widget>[
                  if (_errorCause != null)
                    LoadStateView.forError(_errorCause!, onRetry: _load)
                  else
                    LoadStateView(error: _error, offline: false, onRetry: _load),
                ]
              : _content(DsColors.of(context)),
    );
  }

  List<Widget> _content(DsColors c) {
    final TrustLevel level = _trust?.level ?? TrustLevel.unseen;
    final bool changed = level == TrustLevel.verifiedChanged || level == TrustLevel.changed;
    // Lime only invites when nothing speaks against it.
    final bool caution = changed || _typedMatches == false;
    return <Widget>[
      if (level == TrustLevel.verifiedChanged)
        _Alarm(
          title: '${widget.name}\'s key CHANGED',
          body: 'You verified ${widget.name} before and their keys are different now. Do not trust them '
              'until you compare the new safety number in person.',
        ),
      if (level == TrustLevel.changed)
        DsNotice(
          tone: DsNoticeTone.warning,
          live: true,
          semanticPrefix: 'Notice',
          title: '${widget.name}\'s key changed',
          message: 'This is not a key you verified, but it is different from the one this phone saw before.',
        ),
      Builder(builder: (BuildContext context) {
        final Widget heading = Semantics(
          header: true,
          child: Text(
            'Safety number with ${widget.name}',
            style: inter(16, weight: FontWeight.w700, color: c.text),
          ),
        );
        // Large text: the state goes under the heading.
        if (largeText(context)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[heading, const SizedBox(height: AppSpace.sm), _TrustPill(level: level)],
          );
        }
        return Row(
          children: <Widget>[
            Expanded(child: heading),
            const SizedBox(width: AppSpace.sm),
            _TrustPill(level: level),
          ],
        );
      }),
      Para(
        'Meet ${widget.name}, or call a number you already trust, and read these digits to each other. '
        'If every group matches on both phones, the keys are genuine and no one is in between. '
        'The server cannot do this check for you.',
        style: inter(13, line: 1.5, color: c.textSecondary),
      ),
      _NumberCard(digits: _number ?? '', onCopy: _copy),
      Center(
        child: Semantics(
          label: 'QR code of the safety number',
          child: Container(
            decoration: BoxDecoration(color: kMapPaper, borderRadius: BorderRadius.circular(AppRadius.md)),
            padding: const EdgeInsets.all(AppSpace.md),
            child: QrImageView(
              data: 'Orbitly safety number\n${_number ?? ''}',
              size: 156,
              padding: EdgeInsets.zero,
              eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: AppColors.onAccent),
              dataModuleStyle: const QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: AppColors.onAccent,
              ),
            ),
          ),
        ),
      ),
      DsTextField(
        inset: 0,
        label: 'Type or paste the number from their phone',
        controller: _typed,
        keyboardType: TextInputType.number,
        hint: '12 groups of 5 digits',
        helper: 'Compared on this phone only',
        onChanged: (_) => setState(() => _typedMatches = null),
      ),
      Padding(
        // The help line over it is 1.4 tall in the mockup.
        padding: const EdgeInsets.only(top: 2),
        child: DsSurface(
          child: DsPillButton.secondary(
            label: 'Compare',
            icon: OrbIcons.compare,
            height: 48,
            fontSize: 14,
            radius: AppRadius.md,
            onPressed: _compare,
          ),
        ),
      ),
      if (_typedMatches != null) _Verdict(match: _typedMatches!),
      if (level == TrustLevel.verified)
        DsPillButton.secondary(
          label: 'Remove verification',
          height: 52,
          onPressed: () async {
            await _svc.trust.clearVerified(widget.userId);
            await _load();
          },
        )
      else
        _MarkVerified(
          strong: !caution,
          onPressed: () async {
            await _svc.markVerified(widget.userId, _theirs);
            await _load();
          },
        ),
      const DsGap(AppSpace.lg),
      Semantics(
        header: true,
        child: Text(
          '${widget.name}\'s keys (${_theirs.length})',
          style: inter(13, weight: FontWeight.w600, color: c.muted),
        ),
      ),
      if (_theirs.isNotEmpty)
        PlainRows(
          children: <Widget>[
            for (final DeviceKey k in _theirs) _keyRow(c, k),
          ],
        ),
    ];
  }

  Widget _keyRow(DsColors c, DeviceKey k) {
    final bool owner = _ownerApproved.contains(k.deviceId);
    return PlainRow(
      key: Key('key-${k.deviceId}'),
      minHeight: owner ? 72 : 60,
      icon: k.isRecovery ? OrbIcons.shield : OrbIcons.phone,
      iconColor: c.muted,
      title: '${k.isRecovery ? 'Recovery phrase' : 'Device'} · ${k.short}',
      subtitle: 'Since ${formatDate(k.createdAt)}'
          '${k.isRoot ? '' : ' · added by another of their keys'}'
          '${owner ? '\nApproved by the owner without a second admin' : ''}',
    );
  }
}

/// The loud one: a key this person was VERIFIED with is not theirs any more.
class _Alarm extends StatelessWidget {
  const _Alarm({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Warning',
      child: Container(
        padding: const EdgeInsets.all(AppSpace.s14),
        decoration: BoxDecoration(
          color: c.dangerSoft,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: c.danger, width: 2),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(OrbIcons.warning, size: 24, color: c.dangerAccent),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: inter(15, weight: FontWeight.w700, color: c.dangerText)),
                  const SizedBox(height: AppSpace.xs),
                  Para(body, style: inter(13, line: 1.5, color: c.dangerText)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Verified" and the rest (local only; never sent anywhere).
class _TrustPill extends StatelessWidget {
  const _TrustPill({required this.level});

  final TrustLevel level;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final (String label, IconData icon, Color fill, Color ink) = switch (level) {
      TrustLevel.verified => ('Verified', OrbIcons.shieldCheck, Color.alphaBlend(c.accentSoft, c.page), c.accentSoftText),
      TrustLevel.verifiedChanged => ('KEY CHANGED', OrbIcons.warning, c.dangerSoft, c.dangerText),
      TrustLevel.changed => ('Key changed', OrbIcons.warning, c.warningSoft, c.warningText),
      TrustLevel.seen => ('Not verified', OrbIcons.infoDot, c.isDark ? c.raised : c.selected, c.textSecondary),
      TrustLevel.unseen => ('No key yet', OrbIcons.infoDot, c.isDark ? c.raised : c.selected, c.textSecondary),
    };
    return Container(
      constraints: const BoxConstraints(minHeight: 28),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: ink),
          const SizedBox(width: 6),
          Text(label, style: inter(12, weight: FontWeight.w700, color: ink)),
        ],
      ),
    );
  }
}

/// The digits, four groups a line, selectable, with a copy button.
class _NumberCard extends StatelessWidget {
  const _NumberCard({required this.digits, required this.onCopy});

  final String digits;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final List<String> g = digits.split(' ');
    final String rows = <String>[
      for (int i = 0; i < g.length; i += 4) g.sublist(i, i + 4 > g.length ? g.length : i + 4).join('  '),
    ].join('\n');
    return DsCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            container: true,
            label: 'Safety number: ${g.join(', ')}',
            child: ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: SelectableText(rows, style: AppType.mono.copyWith(fontSize: 17, height: 2, color: c.text)),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: DsPillButton.text(
              label: 'Copy number',
              icon: OrbIcons.copyBack,
              iconSize: 16,
              fontSize: 13,
              padding: 0,
              color: c.text,
              onPressed: onCopy,
            ),
          ),
        ],
      ),
    );
  }
}

/// What "Compare" found, in capital words as well as colour.
class _Verdict extends StatelessWidget {
  const _Verdict({required this.match});

  final bool match;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: match ? Color.alphaBlend(c.accentSoft, c.card) : c.dangerSoft,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: match ? c.accentInk.withValues(alpha: 0.4) : c.dangerBorder),
        ),
        child: Para(
          match
              ? 'MATCH - the numbers are identical.'
              : 'DOES NOT MATCH - do not verify. Someone may be intercepting.',
          style: inter(14, weight: FontWeight.w700, line: 1.4, color: match ? c.accentSoftText : c.dangerText),
        ),
      ),
    );
  }
}

/// Lime when the numbers may be trusted, plain grey (it still works) when something is wrong.
class _MarkVerified extends StatelessWidget {
  const _MarkVerified({required this.strong, required this.onPressed});

  final bool strong;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (strong) {
      return DsPillButton(
        label: 'Mark as verified',
        icon: OrbIcons.shieldCheck,
        iconSize: 20,
        height: 52,
        onPressed: onPressed,
      );
    }
    final DsColors c = DsColors.of(context);
    final BorderRadius r = BorderRadius.circular(AppRadius.button);
    return Semantics(
      container: true,
      button: true,
      child: Material(
        color: c.raised,
        // In the light theme the fill is the page colour, so an edge shows the button.
        shape: RoundedRectangleBorder(
          borderRadius: r,
          side: Theme.of(context).brightness == Brightness.light
              ? BorderSide(color: c.borderStrong)
              : BorderSide.none,
        ),
        child: InkWell(
          borderRadius: r,
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(OrbIcons.shieldCheck, size: 20, color: c.text),
                  const SizedBox(width: AppSpace.sm),
                  Flexible(
                    child: Text('Mark as verified', style: inter(15, weight: FontWeight.w700, color: c.text)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
