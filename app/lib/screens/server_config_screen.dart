import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/auth_service.dart';
import '../services/invite_link.dart';
import '../services/pending_invite.dart';
import '../services/secure_url.dart';
import '../services/server_config.dart';
import '../services/tile_config.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'welcome_screen.dart';
import 'privacy_policy_screen.dart';
import 'sign_up_screen.dart';

/// Server URL screen (first launch, or Settings → change server).
///
/// The user enters their Orbitly server URL, we ping `/healthz`, then
/// persist it for API + WebSocket calls.
class ServerConfigScreen extends StatefulWidget {
  const ServerConfigScreen({super.key, this.allowCancel = false, this.signOut, this.invite});

  /// The invite the app was opened with before any server was set: its address is filled in and named, and nothing is
  /// sent to it until the person taps Connect.
  final InviteLink? invite;

  /// Sign-out used when the host changes (tests inject a fake).
  final Future<void> Function()? signOut;

  /// When true, show a back control so Settings can return without saving.
  final bool allowCancel;

  @override
  State<ServerConfigScreen> createState() => _ServerConfigScreenState();
}

class _ServerConfigScreenState extends State<ServerConfigScreen> {
  final TextEditingController _controller = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (ServerConfig.instance.isConfigured) {
      _controller.text = ServerConfig.instance.apiBaseUrl;
    } else if (widget.invite != null) {
      _controller.text = widget.invite!.server;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Back to the server from before the attempt (none on a fresh app).
  Future<void> _restore(String previous) =>
      previous.isEmpty ? ServerConfig.instance.clear() : ServerConfig.instance.setUrl(previous);

  Future<void> _save() async {
    final url = _controller.text.trim();
    if (url.isEmpty) {
      setState(() => _error = 'Please enter your server URL.');
      return;
    }
    if (normalizeHttpsBaseUrl(url) == null) {
      setState(() => _error = 'Enter a valid HTTPS server URL.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final String previous = ServerConfig.instance.apiBaseUrl;
    try {
      // Tokens and the saved password were issued by the OLD host: never let
      // them travel to a different one. Sign out before pointing elsewhere.
      final String? nextNorm = normalizeHttpsBaseUrl(url);
      final String? prevNorm =
          previous.isEmpty ? null : normalizeHttpsBaseUrl(previous);
      if (prevNorm != null && nextNorm != prevNorm) {
        await (widget.signOut ?? AuthService.logout)();
      }
      await ServerConfig.instance.setUrl(url);
      await ApiClient.healthz();
      await TileConfig.instance.refresh();
      // Another address than the one of the invite: the code does not belong there.
      if (PendingInvite.current.value != null && PendingInvite.current.value!.server != ServerConfig.instance.apiBaseUrl) PendingInvite.clear();
      if (!mounted) return;
      final bool invited = widget.invite != null && PendingInvite.code != null;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => invited ? const SignUpScreen() : const WelcomeScreen()),
        (route) => false,
      );
    } on ApiException catch (e) {
      await _restore(previous);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (_) {
      await _restore(previous);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not reach that server. Check the URL and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return DsScreen(
      title: 'Server',
      showBack: widget.allowCancel ? null : false,
      topGap: 52,
      actions: <Widget>[
        DsBusyButton(label: 'Connect', busy: _saving, onPressed: _save),
        DsButton.text(
          label: 'Privacy policy',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const PrivacyPolicyScreen(),
            ),
          ),
        ),
      ],
      children: <Widget>[
        const Center(child: OrbitlyTile(size: 88, iconSize: 52, radius: AppRadius.xl)),
        const DsGap(20),
        if (widget.invite != null)
          DsHeading(
            'Connect to ${Uri.parse(widget.invite!.server).host}?',
            key: const Key('server-invite-host'),
            subtitle: 'Your invite is for this server. Your account, password and circle will live there, so check with the '
                'person who invited you that the address is right.',
            center: true,
            padding: EdgeInsets.zero,
          )
        else
          const DsHeading(
            'Connect to your server',
            subtitle: 'Requires a self-hosted Orbitly server with HTTPS. '
                'Ask your server administrator for its secure address.',
            center: true,
            padding: EdgeInsets.zero,
          ),
        const DsGap(28),
        DsTextField(
          label: 'Server URL',
          controller: _controller,
          enabled: !_saving,
          hint: 'https://openfamily.example.com',
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _save(),
        ),
        if (_error != null) ErrorMessage(_error!),
        const DsIconNote(
          OrbIcons.lockTall,
          'Your HTTPS server URL is stored on this device only. It is sent nowhere except your own server.',
        ),
      ],
    );
  }
}
