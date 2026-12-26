import 'dart:async';

import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/auth_service.dart';
import '../services/device_service.dart';
import '../services/diagnostics/diagnostics_reporter.dart';
import '../services/push_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'app_shell.dart';
import 'reset_password_screen.dart';
import 'sign_up_screen.dart';

/// Log In for existing users. Accepts an email address OR phone number plus
/// a password, persists tokens via [AuthService] (flutter_secure_storage),
/// and navigates to the map.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _identifier = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _totpCode = TextEditingController();
  bool _totpRequired = false;
  bool _useRecovery = false;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _identifier.dispose();
    _password.dispose();
    _totpCode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (_identifier.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    if (_totpRequired && _totpCode.text.trim().isEmpty) {
      setState(() => _error = _useRecovery
          ? 'Enter one of your recovery codes.'
          : 'Enter your two-factor code.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await AuthService.login(
        identifier: _identifier.text.trim(),
        password: _password.text,
        totpCode: _totpRequired ? _totpCode.text.trim().replaceAll(' ', '') : null,
      );
    } on TotpRequiredException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        // The page now asks for the code itself; only a second refusal is an error.
        _error = _totpRequired ? e.message : null;
        _totpRequired = true;
      });
      return;
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
      return;
    } on SessionExpiredException {
      // The app root already redirected to login; abort our own navigation.
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = 'Something went wrong. Please try again.';
      });
      return;
    }

    // Auth succeeded; register the device (best-effort, non-blocking).
    try {
      await DeviceService.ensureRegistered();
      unawaited(DiagnosticsAutoReport.maybeReport(force: true));
      await PushService.sync();
    } on SessionExpiredException {
      // Session expired during device registration; the app root already
      // redirected to login. Abort navigation so we don't land on a protected
      // screen with cleared tokens.
      return;
    } catch (_) {
      // Non-fatal: device registration can be retried later.
    }

    if (!mounted) return;
    // Clear the whole stack (including the welcome screen underneath) so the
    // Android back button on the map exits the app instead of revealing the
    // logged-out welcome screen.
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const AppShell()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Over an open keyboard only "Sign in" stays: with all three pinned there was no room left
    // for the field being typed in.
    final bool typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return DsScreen(
      title: 'Sign in',
      backSize: 46,
      notice: _error == null ? null : DsMessage(_error!, topGap: 0),
      topGap: _totpRequired ? 20 : 28,
      actions: <Widget>[
        DsBusyButton(
          label: 'Sign in',
          busy: _submitting,
          onPressed: _submit,
        ),
        if (!typing) ...<Widget>[
          DsButton.secondary(
            label: 'Have a reset code?',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ResetPasswordScreen(
                  initialEmail: _identifier.text.trim(),
                ),
              ),
            ),
          ),
          AuthSwitchLine(
            question: "Don't have an account?",
            action: 'Sign up',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SignUpScreen()),
            ),
          ),
        ],
      ],
      children: <Widget>[
        if (!_totpRequired)
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: OrbitlyTile(size: 56, iconSize: 33, radius: AppRadius.lg),
          ),
        DsHeading(
          _totpRequired ? 'Two-step check' : 'Welcome back',
          subtitle: _totpRequired
              ? 'Enter the code from your authenticator app to finish signing in.'
              : 'Sign in to see your people.',
          padding: EdgeInsets.zero,
        ),
        const DsGap(20),
        DsTextField(
          key: const ValueKey<String>('login-email'),
          label: 'Email',
          controller: _identifier,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          autofillHints: const <String>[AutofillHints.username],
          onChanged: (_) {
            // A different account may not need 2FA; reset the flag
            // and any stale code/error from the previous attempt.
            if (_totpRequired) {
              setState(() {
                _totpRequired = false;
                _totpCode.clear();
                _useRecovery = false;
                _error = null;
              });
            }
          },
        ),
        DsTextField(
          key: const ValueKey<String>('login-password'),
          label: 'Password',
          controller: _password,
          obscure: true,
          autofillHints: const <String>[AutofillHints.password],
          onSubmitted: (_) => _submit(),
        ),
        if (_totpRequired) ...<Widget>[
          DsTextField(
            key: const ValueKey<String>('login-code'),
            label: _useRecovery ? 'Recovery code' : 'Two-factor code',
            controller: _totpCode,
            hint: _useRecovery ? 'ABCDE-FGHJK' : '6-digit code',
            keyboardType: _useRecovery ? TextInputType.text : TextInputType.number,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const <String>[AutofillHints.oneTimeCode],
            style: const TextStyle(letterSpacing: 2),
            onSubmitted: (_) => _submit(),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: DsButton.text(
              label: _useRecovery ? 'Use an authenticator code instead' : 'Lost your device? Use a recovery code',
              padding: 0,
              onPressed: _submitting
                  ? null
                  : () => setState(() {
                        _useRecovery = !_useRecovery;
                        _totpCode.clear();
                        _error = null;
                      }),
            ),
          ),
        ],
      ],
    );
  }
}
