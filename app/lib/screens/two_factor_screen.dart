import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../models/security_models.dart';
import '../services/otpauth_launcher.dart';
import '../services/security_api.dart';
import '../services/security_format.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'security_widgets.dart' show errorText;

enum _Step { password, verify, recovery, disable }

/// Turn two-factor authentication on or off.
///
/// Pops with `true` when the enabled state changed.
class TwoFactorScreen extends StatefulWidget {
  const TwoFactorScreen({
    super.key,
    required this.enabled,
    this.api = const ApiSecurityApi(),
    this.openAuthenticator,
    this.shareText,
  });

  final bool enabled;
  final SecurityApi api;

  /// Overridable for tests. Defaults to the Android intent launcher.
  final Future<bool> Function(String uri)? openAuthenticator;
  final Future<void> Function(String text)? shareText;

  @override
  State<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends State<TwoFactorScreen> {
  final TextEditingController _password = TextEditingController();
  final TextEditingController _code = TextEditingController();
  late _Step _step = widget.enabled ? _Step.disable : _Step.password;
  TotpSetup? _setup;
  List<String> _recovery = <String>[];
  bool _saved = false;
  bool _busy = false;
  bool _changed = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() body) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await body();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startSetup() async {
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter your password to continue.');
      return;
    }
    await _run(() async {
      final TotpSetup s = await widget.api.totpSetup(_password.text);
      if (!mounted) return;
      _password.clear();
      setState(() => _setup = s);
      setState(() => _step = _Step.verify);
    });
  }

  Future<void> _enable() async {
    final String code = normalizeCode(_code.text);
    if (!isTotpShape(code)) {
      setState(() => _error = 'Enter the 6-digit code from your app.');
      return;
    }
    await _run(() async {
      final List<String> codes = await widget.api.totpEnable(code);
      if (!mounted) return;
      _code.clear();
      _changed = true;
      setState(() {
        _recovery = codes;
        _step = _Step.recovery;
      });
    });
  }

  Future<void> _disable() async {
    if (_password.text.isEmpty || _code.text.trim().isEmpty) {
      setState(() => _error = 'Enter your password and a code.');
      return;
    }
    await _run(() async {
      await widget.api.totpDisable(
        password: _password.text,
        code: normalizeCode(_code.text),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    });
  }

  Future<void> _openApp() async {
    final String uri = _setup?.otpauthUri ?? '';
    final bool ok = await (widget.openAuthenticator ?? OtpauthLauncher.open)(uri);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No authenticator app found. Copy the key instead.'),
        ),
      );
    }
  }

  Future<void> _share() async {
    final String text = 'Orbitly recovery codes:\n${_recovery.join('\n')}';
    try {
      if (widget.shareText != null) {
        await widget.shareText!(text);
      } else {
        await Share.share(text, subject: 'Orbitly recovery codes');
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the share sheet')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool lockBack = _step == _Step.recovery && !_saved;
    return PopScope(
      canPop: !lockBack,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop && lockBack && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Save your recovery codes and tick the box first.'),
            ),
          );
        }
      },
      child: switch (_step) {
        _Step.password => _page(
            step: 1,
            heading: 'Add a second step',
            subtitle: 'Sign in with a 6-digit code from an authenticator app '
                'as well as your password. Confirm your password to begin.',
            action: DsBusyButton(label: 'Continue', onPressed: _startSetup, busy: _busy),
            children: <Widget>[
              DsTextField(
                label: 'Password',
                controller: _password,
                obscure: true,
                enabled: !_busy,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _startSetup(),
              ),
            ],
          ),
        _Step.verify => _page(
            step: 2,
            heading: 'Add it to your app',
            subtitle: 'Add this account to your authenticator app, then enter '
                'the 6-digit code it shows. Two-factor stays off until you '
                'confirm.',
            action: DsBusyButton(label: 'Turn on', onPressed: _enable, busy: _busy),
            children: _verifyStep(),
          ),
        _Step.recovery => _page(
            step: 3,
            heading: 'Save your recovery codes',
            action: DsBusyButton(
              label: 'Done',
              onPressed: _saved ? () => Navigator.of(context).pop(_changed) : null,
            ),
            children: _recoveryStep(),
          ),
        _Step.disable => _page(
            heading: 'Two-factor is on',
            subtitle: 'To turn it off, confirm with your password and a '
                'current code or an unused recovery code.',
            action: DsBusyButton(
              label: 'Turn off two-factor',
              onPressed: _disable,
              busy: _busy,
              style: DsPillStyle.danger,
            ),
            children: <Widget>[
              DsTextField(label: 'Password', controller: _password, obscure: true, enabled: !_busy),
              _codeField('Authenticator or recovery code', _disable),
            ],
          ),
      },
    );
  }

  Widget _page({
    int? step,
    required String heading,
    String? subtitle,
    required Widget action,
    required List<Widget> children,
  }) {
    final DsColors c = DsColors.of(context);
    // The back button stays (it says what is missing) but looks quiet until the codes are saved.
    final bool locked = _step == _Step.recovery && !_saved;
    const String title = 'Two-factor';
    return DsScreen(
      title: title,
      backSize: 46,
      header: locked
          ? DsPageHeader(
              title: title,
              showBack: false,
              leading: DsIconButton(
                icon: OrbIcons.back,
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                size: 46,
                color: c.text.withValues(alpha: 0.4),
                fill: c.card.withValues(alpha: 0.4),
                borderColor: c.border.withValues(alpha: 0.04),
                onPressed: () => Navigator.maybePop(context),
              ),
            )
          : null,
      step: step,
      totalSteps: step == null ? null : 3,
      topGap: step == null ? 20 : AppSpace.md,
      notice: _error == null ? null : DsMessage(_error!, topGap: 0),
      actions: <Widget>[action],
      children: <Widget>[
        DsTitle(heading),
        if (subtitle != null) DsParagraph(subtitle),
        ...children,
      ],
    );
  }

  Widget _codeField(String label, Future<void> Function() submit, {String? hint}) => DsTextField(
        label: label,
        controller: _code,
        enabled: !_busy,
        hint: hint,
        // While setting up there are no recovery codes yet.
        helper: hint != null ? null : '6-digit code, or a recovery code like ABCDE-FGHJK',
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.characters,
        autofillHints: const <String>[AutofillHints.oneTimeCode],
        style: hint == null ? null : const TextStyle(letterSpacing: 4),
        onSubmitted: (_) => submit(),
      );

  List<Widget> _verifyStep() {
    final TotpSetup s = _setup!;
    final DsColors c = DsColors.of(context);
    return <Widget>[
      const DsGap(20),
      Text('Setup key', style: AppType.label.copyWith(height: AppType.normalLine, color: c.text)),
      Semantics(
        container: true,
        label: 'Setup key',
        child: Container(
          constraints: const BoxConstraints(minHeight: 58),
          padding: const EdgeInsetsDirectional.only(start: 14, end: 6),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: c.borderStrong),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                  child: SelectableText(
                    formatSecret(s.secret),
                    style: AppType.mono.copyWith(fontSize: 15, height: 1.6, letterSpacing: 1, color: c.text),
                  ),
                ),
              ),
              DsIconButton(
                plain: true,
                icon: OrbIcons.copy,
                color: c.textSecondary,
                tooltip: 'Copy Setup key',
                onPressed: () => copyWithNote(context, s.secret, 'Setup key'),
              ),
            ],
          ),
        ),
      ),
      if (OtpauthLauncher.isSupported || widget.openAuthenticator != null)
        DsButton.secondary(
          onPressed: _openApp,
          icon: OrbIcons.openExternal,
          label: 'Open in authenticator app',
        ),
      const DsGap(24),
      _codeField('6-digit code', _enable, hint: '123456'),
    ];
  }

  List<Widget> _recoveryStep() => <Widget>[
        const DsNotice(
          tone: DsNoticeTone.warning,
          icon: OrbIcons.warningSlim,
          message: 'Two-factor is on. These one-time recovery codes are shown only once. Each works a single time if '
              'you lose your authenticator. Store them somewhere safe.',
        ),
        Semantics(
          container: true,
          label: 'Recovery codes',
          child: _Pairs(<Widget>[for (final String code in _recovery) _RecoveryCode(code)]),
        ),
        _Pairs(<Widget>[
          DsButton.secondary(
            label: 'Copy all ${_recovery.length}',
            semanticLabel: 'Copy all ${_recovery.length} recovery codes',
            icon: OrbIcons.copy,
            height: 48,
            onPressed: () => copyWithNote(context, _recovery.join('\n'), 'Recovery codes'),
          ),
          DsButton.secondary(label: 'Share or save', icon: OrbIcons.shareBox, height: 48, onPressed: _share),
        ]),
        // The row brings 2 dp more of its own than the mockup's.
        const DsGap(AppSpace.s10),
        DsCheckRow(
          label: 'I saved these recovery codes',
          value: _saved,
          onChanged: (bool v) => setState(() => _saved = v),
        ),
      ];
}

class _RecoveryCode extends StatelessWidget {
  const _RecoveryCode(this.code);

  final String code;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs, vertical: AppSpace.sm),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(AppRadius.tile),
        border: Border.all(color: c.border),
      ),
      child: SelectableText(
        code,
        textAlign: TextAlign.center,
        style: AppType.mono.copyWith(fontSize: 14, height: AppType.normalLine, color: c.text),
      ),
    );
  }
}

/// Two equal columns 8 dp apart; one column at very large text.
class _Pairs extends StatelessWidget {
  const _Pairs(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final bool single = largeText(context, 1.4);
    if (single) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: dsSpaced(children, AppSpace.sm));
    }
    return Column(
      children: <Widget>[
        for (int i = 0; i < children.length; i += 2) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpace.sm),
          Row(
            children: <Widget>[
              Expanded(child: children[i]),
              const SizedBox(width: AppSpace.sm),
              Expanded(child: i + 1 < children.length ? children[i + 1] : const SizedBox.shrink()),
            ],
          ),
        ],
      ],
    );
  }
}
