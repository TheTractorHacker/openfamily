import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../models/security_models.dart';
import '../services/api_client.dart';
import '../services/e2ee/e2ee_app.dart';
import '../services/e2ee/key_backup.dart';
import '../services/security_api.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import 'change_password_screen.dart';
import 'delete_account_screen.dart';
import 'encryption_keys_screen.dart';
import 'issue_reset_code_screen.dart';
import 'security_widgets.dart' show LoadStateView, errorText;
import 'sessions_screen.dart';
import 'two_factor_screen.dart';
import '../services/error_copy.dart';

/// Hub for account security: two-factor, sessions, password, data export and
/// account deletion. Reached from Settings.
class SecurityScreen extends StatefulWidget {
  const SecurityScreen({
    super.key,
    this.api = const ApiSecurityApi(),
    this.shareExport,
    this.keyBackup,
    this.backUpNow,
  });

  final SecurityApi api;

  /// "Keep this phone's key safe through reinstalls". Defaults to the app's (null where the platform has none,
  /// then the row is not shown).
  final KeyBackup? keyBackup;

  /// Saves the live key's copy after the switch is turned on; false when it could not be saved. Defaults to the
  /// app's E2EE service.
  final Future<bool> Function()? backUpNow;

  /// Hands the exported JSON text to the OS. Overridable for tests.
  final Future<void> Function(String json)? shareExport;

  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  AccountInfo? _account;
  String? _loadError;
  ErrorCopy? _loadCopy;
  bool _exporting = false;
  KeyBackup? _keyBackup;
  bool? _keyBackupOn;
  bool _keyBackupBusy = false;

  /// What the row can honestly say about the copy: null = nothing known to be wrong.
  KeyBackupMiss? _keyBackupReach;
  bool _keyBackupSaveFailed = false;

  @override
  void initState() {
    super.initState();
    _keyBackup = widget.keyBackup ?? E2eeApp.keyBackup;
    _load();
    _loadKeyBackup();
  }

  Future<void> _loadKeyBackup() async {
    final KeyBackup? kb = _keyBackup;
    if (kb == null) return;
    final bool on = await kb.enabled();
    final KeyBackupMiss? reach = on ? await kb.reach() : null;
    if (mounted) {
      setState(() {
        _keyBackupOn = on;
        _keyBackupReach = reach;
      });
    }
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// One change at a time (the row is disabled meanwhile). The switch always ends showing what is stored, and the
  /// message names what actually happened: turning it on says whether the copy was made, turning it off whether the
  /// copy was removed.
  Future<void> _setKeyBackup(bool on) async {
    final KeyBackup? kb = _keyBackup;
    if (kb == null || _keyBackupBusy) return;
    setState(() {
      _keyBackupBusy = true;
      _keyBackupOn = on;
      _keyBackupSaveFailed = false;
    });
    String? message;
    bool saveFailed = false;
    try {
      final bool ok = await kb.setEnabled(on);
      if (on) {
        saveFailed = !await (widget.backUpNow ?? E2eeApp.service.backUpIdentityNow)();
        if (saveFailed) {
          message = 'The copy could not be saved right now, so the key is only on this phone for the moment. '
              'The app tries again at the next start.';
        }
      } else if (!ok) {
        message = 'The copy could not be removed right now. The app tries again at the next start.';
      }
    } catch (_) {
      message = on
          ? 'The setting could not be turned on. Nothing was changed.'
          : 'The setting could not be turned off. Nothing was changed.';
    }
    bool shown = on;
    try {
      shown = await kb.enabled();
    } catch (_) {}
    final KeyBackupMiss? reach = shown ? await kb.reach() : null;
    if (!mounted) return;
    setState(() {
      _keyBackupBusy = false;
      _keyBackupOn = shown;
      _keyBackupReach = reach;
      _keyBackupSaveFailed = shown && saveFailed;
    });
    if (message != null) _say(message);
  }

  /// A short line that tells the person when the promise of the row does not hold on this phone (null = nothing
  /// known to be wrong). The full wording is in [_keyBackupInfo].
  String? get _keyBackupProblem {
    if (_keyBackupOn != true) return null;
    final bool ios = defaultTargetPlatform == TargetPlatform.iOS;
    if (_keyBackupReach == KeyBackupMiss.unavailable) {
      return ios ? 'Not available on this iPhone, so no copy is kept.' : 'No copy kept: Google Play services is missing.';
    }
    if (_keyBackupReach == KeyBackupMiss.storeError || _keyBackupSaveFailed) {
      return 'The copy could not be saved right now.';
    }
    return null;
  }

  /// The longer wording of the problem line, shown behind the (i).
  String? get _keyBackupProblemLong {
    if (_keyBackupProblem == null) return null;
    final bool ios = defaultTargetPlatform == TargetPlatform.iOS;
    if (_keyBackupReach == KeyBackupMiss.unavailable) {
      return ios
          ? 'Not available on this iPhone, so no copy is kept.'
          : 'Not available on this phone (Google Play services is missing), so no copy is kept. After a reinstall '
              'you would set up encryption again.';
    }
    return 'The copy could not be saved right now. The app tries again at the next start.';
  }

  static String get _keyBackupText => defaultTargetPlatform == TargetPlatform.iOS
      ? 'Kept in this iPhone\'s keychain, which stays when the app is deleted, so you do not have to set up '
          'encryption again after reinstalling. It can also come back when you restore an encrypted iPhone backup. '
          'It never goes to iCloud Keychain. Turn off to keep the key only on this phone.'
      : 'When Google backup is on, the key is stored encrypted in your Google account so you do not have to set up '
          'encryption again after reinstalling. This needs Google Play services and a screen lock; without a screen '
          'lock the copy stays on this phone only. Turn off to keep the key only on this phone.';

  /// The row's own words while a copy is kept: where it lives. The conditions are behind the (i).
  static String get _keyBackupOnText => defaultTargetPlatform == TargetPlatform.iOS
      ? 'Kept through reinstalls, in this iPhone\'s keychain. It never goes to iCloud Keychain.'
      : 'Kept through reinstalls. With Google backup on, stored encrypted in your Google account.';

  /// Everything the row used to say, now behind its (i).
  String get _keyBackupInfo {
    final String? problem = _keyBackupProblemLong;
    return problem == null ? _keyBackupText : '$_keyBackupText\n\n$problem';
  }

  Future<void> _load() async {
    setState(() {
      _loadError = null;
      _loadCopy = null;
    });
    try {
      final AccountInfo a = await widget.api.getAccount();
      if (!mounted) return;
      setState(() => _account = a);
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = errorText(e);
        _loadCopy = describeError(e);
      });
    }
  }

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push<Object?>(
      MaterialPageRoute<Object?>(builder: (_) => screen),
    );
    if (mounted) _load();
  }

  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final String json = await widget.api.exportMyData();
      if (widget.shareExport != null) {
        await widget.shareExport!(json);
      } else {
        await Share.shareXFiles(
          <XFile>[
            XFile.fromData(
              utf8.encode(json),
              mimeType: 'application/json',
              name: 'orbitly-export.json',
            ),
          ],
          fileNameOverrides: <String>['orbitly-export.json'],
          subject: 'Orbitly data export',
        );
      }
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ApiException && e.status == 429
                  ? 'You can export twice an hour. Try again later.'
                  : errorText(e),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AccountInfo? a = _account;
    if (a == null) {
      return DsScreen(
        title: 'Security',
        backSize: 46,
        body: LoadStateView(
          error: _loadError,
          offline: _loadCopy?.connection ?? false,
          title: _loadCopy?.title,
          onRetry: _load,
        ),
      );
    }
    final String? problem = _keyBackupProblem;
    return DsScreen(
      title: 'Security',
      backSize: 46,
      children: <Widget>[
        const DsSectionHeader('Sign in'),
        DsRowGroup(children: <Widget>[
          DsListRow(
            title: 'Two-factor authentication',
            subtitle: a.totpEnabled ? 'On' : 'Off',
            chevron: true,
            onTap: () => _push(TwoFactorScreen(
              enabled: a.totpEnabled,
              api: widget.api,
            )),
          ),
          DsListRow(
            title: 'Active sessions',
            subtitle: 'Where you are signed in',
            chevron: true,
            onTap: () => _push(SessionsScreen(api: widget.api)),
          ),
          DsListRow(
            title: 'Change password',
            subtitle: 'Signs out your other devices',
            chevron: true,
            onTap: () => _push(ChangePasswordScreen(
              totpEnabled: a.totpEnabled,
              api: widget.api,
            )),
          ),
          if (a.isFamilyAdmin)
            DsListRow(
              title: 'Issue a reset code',
              subtitle: 'If a member forgot their password',
              chevron: true,
              onTap: () => _push(IssueResetCodeScreen(
                selfId: a.id,
                api: widget.api,
              )),
            ),
        ]),
        const DsSectionHeader('Encryption'),
        DsRowGroup(children: <Widget>[
          DsListRow(
            title: 'Encryption keys',
            subtitle: 'Your key and recovery phrase',
            chevron: true,
            onTap: () => _push(const EncryptionKeysScreen()),
          ),
          if (_keyBackup != null && _keyBackupOn != null)
            DsToggleRow(
              key: const Key('key-backup-switch'),
              title: 'Key backup',
              subtitle: problem ?? (_keyBackupOn! ? _keyBackupOnText : 'Only on this phone'),
              subtitleColor: problem == null ? null : DsColors.of(context).dangerLink,
              info: _keyBackupInfo,
              infoTitle: 'Keep this phone\'s key through reinstalls',
              // One height for on, off and "could not be saved": the page does not jump under the finger.
              minHeight: 102,
              value: _keyBackupOn!,
              onChanged: _keyBackupBusy ? null : _setKeyBackup,
            ),
        ]),
        const DsSectionHeader('Your data'),
        DsRowGroup(children: <Widget>[
          DsListRow(
            title: 'Download my data',
            subtitle: _exporting ? 'Preparing your file...' : 'Profile, places and location history',
            trailing: _exporting
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : null,
            chevron: !_exporting,
            onTap: _exporting ? null : _export,
          ),
        ]),
        const DsGap(AppSpace.xl),
        DsRowGroup(children: <Widget>[
          DsListRow(
            title: 'Delete account',
            subtitle: 'Permanently erase all your data',
            destructive: true,
            chevron: true,
            onTap: () => _push(DeleteAccountScreen(
              totpEnabled: a.totpEnabled,
              api: widget.api,
            )),
          ),
        ]),
      ],
    );
  }
}
