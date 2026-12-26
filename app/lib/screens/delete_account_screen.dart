import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/auth_service.dart';
import '../services/security_api.dart';
import '../services/security_format.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/settings_parts.dart';
import 'security_widgets.dart' show errorText;
import 'welcome_screen.dart';

/// Permanent account deletion with step-up (password, plus a code when
/// two-factor is on) and an explicit irreversible confirmation.
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({
    super.key,
    required this.totpEnabled,
    this.api = const ApiSecurityApi(),
    this.onDeleted,
  });

  final bool totpEnabled;
  final SecurityApi api;

  /// Called after a successful delete. Defaults to clearing local state and
  /// returning to the welcome screen.
  final Future<void> Function(BuildContext context)? onDeleted;

  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final TextEditingController _password = TextEditingController();
  final TextEditingController _code = TextEditingController();
  late final TapGestureRecognizer _toSecurity = TapGestureRecognizer()
    ..onTap = () => Navigator.of(context).maybePop();
  bool _understood = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    _toSecurity.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter your password.');
      return;
    }
    if (widget.totpEnabled && _code.text.trim().isEmpty) {
      setState(() => _error = 'Enter a code from your authenticator app.');
      return;
    }
    final bool sure = await showDsConfirm(
      context,
      title: 'Delete forever?',
      message: 'This cannot be undone.',
      confirmLabel: 'Delete my account',
      destructive: true,
    );
    if (!sure || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.deleteAccount(
        password: _password.text,
        totpCode: widget.totpEnabled ? normalizeCode(_code.text) : null,
      );
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is ApiException && e.status == 409
            ? '${e.message}. Promote another admin first, or remove the '
                'other members.'
            : errorText(e);
      });
      return;
    }
    if (!mounted) return;
    if (widget.onDeleted != null) {
      await widget.onDeleted!(context);
      if (mounted) setState(() => _busy = false);
      return;
    }
    await AuthService.logout(notifyServer: false);
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const WelcomeScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsScreen(
      title: 'Delete account',
      backSize: 46,
      notice: _error == null ? null : DsMessage(_error!, topGap: 0),
      actions: <Widget>[
        DsBusyButton(
          label: 'Delete my account',
          style: DsPillStyle.danger,
          height: 56,
          busy: _busy,
          onPressed: _understood ? _submit : null,
        ),
      ],
      children: <Widget>[
        const SettingsNotice(
          'Deleting your account is permanent and cannot be undone.',
          tone: DsNoticeTone.danger,
          icon: OrbIcons.warningPlain,
        ),
        const DsSectionHeader('What gets deleted'),
        const DsCard(
          padding: EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.s14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _Lost('Your profile, photo and sign-in details'),
              SizedBox(height: AppSpace.sm),
              _Lost('Your devices and every stored location point'),
              SizedBox(height: AppSpace.sm),
              _Lost('Your emergency contacts and active sessions'),
              SizedBox(height: AppSpace.sm),
              _Lost('Your circle too, if you are its only member'),
            ],
          ),
        ),
        ExactLines(
          lineHeight: MediaQuery.textScalerOf(context).scale(13) * 1.5,
          child: Text.rich(
            TextSpan(
              children: <InlineSpan>[
                const TextSpan(
                  text: 'If you are the last admin of a circle that still has other people, promote someone else '
                      'first. Want a copy of your data? ',
                ),
                // This page is only opened from Security, so the way there is back.
                TextSpan(
                  text: 'Download it from Security',
                  style: TextStyle(
                    color: c.accentInk,
                    decoration: TextDecoration.underline,
                    decorationColor: c.accentInk,
                  ),
                  recognizer: _toSecurity,
                ),
                const TextSpan(text: ' before deleting.'),
              ],
            ),
            style: AppType.secondary.copyWith(height: 1.5, color: c.muted),
          ),
        ),
        DsTextField(
          inset: 0,
          controller: _password,
          label: 'Password',
          hint: 'Your password',
          obscure: true,
          enabled: !_busy,
        ),
        if (widget.totpEnabled) SettingsCodeField(controller: _code, enabled: !_busy),
        _Understand(
          value: _understood,
          onChanged: _busy ? null : (bool v) => setState(() => _understood = v),
        ),
      ],
    );
  }
}

/// One thing that goes with the account: a red cross and the words.
class _Lost extends StatelessWidget {
  const _Lost(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Icon(OrbIcons.close, size: 14, color: c.dangerAccent),
          ),
          const SizedBox(width: AppSpace.s10),
          Expanded(child: Text(text, style: AppType.text.copyWith(color: c.text))),
        ],
      ),
    );
  }
}

/// The check box that unlocks the delete button. The whole line toggles.
class _Understand extends StatelessWidget {
  const _Understand({required this.value, required this.onChanged});

  final bool value;

  /// Null disables it.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final ValueChanged<bool>? cb = onChanged;
    return DsTapTarget(
      child: Semantics(
        checked: value,
        enabled: cb != null,
        child: InkWell(
          key: const Key('delete-understand'),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: cb == null ? null : () => cb(!value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: <Widget>[
                if (value)
                  const DsCheckMark(checked: true)
                else
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: c.muted, width: 2),
                    ),
                  ),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Text(
                    'I understand this is permanent',
                    style: AppType.text.copyWith(fontWeight: FontWeight.w600, color: c.text),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
