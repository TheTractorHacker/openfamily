import 'package:flutter/material.dart';

import '../services/security_api.dart';
import '../services/security_format.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'security_widgets.dart' show errorText;

/// "Have a reset code?" flow from the login screen: email + admin-issued code
/// + new password. Every failure from the server is intentionally generic.
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({
    super.key,
    this.initialEmail = '',
    this.api = const ApiSecurityApi(),
  });

  final String initialEmail;
  final SecurityApi api;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  late final TextEditingController _email =
      TextEditingController(text: widget.initialEmail);
  final TextEditingController _code = TextEditingController();
  final TextEditingController _next = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  bool _busy = false;
  bool _done = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_email.text.trim().isEmpty || _code.text.trim().isEmpty) {
      setState(() => _error = 'Enter your email and the reset code.');
      return;
    }
    final String? bad = validateNewPassword(_next.text, _confirm.text);
    if (bad != null) {
      setState(() => _error = bad);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.resetPasswordWithCode(
        email: _email.text.trim(),
        code: _code.text.trim().toUpperCase(),
        newPassword: _next.text,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _done = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_done) {
      return DsScreen(
        title: 'Reset password',
        backSize: 46,
        topGap: 52,
        actions: <Widget>[
          DsButton(label: 'Back to sign in', onPressed: () => Navigator.of(context).pop(true)),
        ],
        children: const <Widget>[
          Center(child: DsHeroIcon(OrbIcons.check)),
          DsGap(20),
          DsHeading(
            'Password updated',
            subtitle: 'All devices were signed out. Sign in with your new password.',
            center: true,
            padding: EdgeInsets.zero,
          ),
        ],
      );
    }
    return DsScreen(
      title: 'Reset password',
      backSize: 46,
      topGap: 20,
      notice: _error == null ? null : DsMessage(_error!, topGap: 0),
      actions: <Widget>[
        DsBusyButton(label: 'Reset password', onPressed: _submit, busy: _busy),
      ],
      children: <Widget>[
        const DsTitle('Use a reset code'),
        const DsParagraph(
          'A family admin can give you a one-time reset code. It works once and expires after 30 minutes.',
        ),
        DsTextField(
          label: 'Email',
          controller: _email,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
        ),
        DsTextField(
          label: 'Reset code',
          controller: _code,
          enabled: !_busy,
          hint: 'ABCDE-FGHJK',
          helper: 'Looks like ABCDE-FGHJK',
          autocorrect: false,
          textCapitalization: TextCapitalization.characters,
        ),
        DsTextField(label: 'New password', controller: _next, enabled: !_busy, obscure: true),
        DsTextField(
          label: 'Confirm new password',
          controller: _confirm,
          enabled: !_busy,
          obscure: true,
          onSubmitted: (_) => _submit(),
        ),
      ],
    );
  }
}
