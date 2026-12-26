import 'package:flutter/material.dart';

import '../models/security_models.dart';
import '../services/api_client.dart';
import '../services/auth_service.dart';
import '../services/security_api.dart';
import '../services/security_format.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/settings_parts.dart';
import 'security_widgets.dart' show LoadStateView, errorText;
import 'welcome_screen.dart';
import '../services/error_copy.dart';

/// Lists active sign-ins; revoke one or log out everywhere.
class SessionsScreen extends StatefulWidget {
  const SessionsScreen({
    super.key,
    this.api = const ApiSecurityApi(),
    this.onSignedOut,
  });

  final SecurityApi api;

  /// Called after "log out everywhere" succeeds. Defaults to clearing local
  /// credentials and returning to the welcome screen.
  final Future<void> Function(BuildContext context)? onSignedOut;

  @override
  State<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends State<SessionsScreen> {
  List<SessionInfo>? _sessions;
  String? _loadError;
  ErrorCopy? _loadCopy;
  final Set<String> _revoking = <String>{};
  bool _loggingOut = false;
  bool _signingOutOthers = false;
  String? _currentId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loadError = null;
      _loadCopy = null;
    });
    try {
      final List<Object?> r = await Future.wait<Object?>(<Future<Object?>>[
        widget.api.listSessions(),
        widget.api.currentSessionId().then<Object?>((String? v) => v).catchError((Object _) => null),
      ]);
      if (!mounted) return;
      setState(() {
        _sessions = r[0] as List<SessionInfo>;
        _currentId = r[1] as String?;
      });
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

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _revoke(SessionInfo s) async {
    setState(() => _revoking.add(s.id));
    try {
      await widget.api.revokeSession(s.id);
      if (!mounted) return;
      setState(() => _sessions = _sessions?.where((x) => x.id != s.id).toList());
      _snack('Signed out of that device.');
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (mounted) _snack(errorText(e));
    } finally {
      if (mounted) setState(() => _revoking.remove(s.id));
    }
  }

  Future<void> _signOutOthers() async {
    final List<SessionInfo> others = (_sessions ?? <SessionInfo>[]).where((SessionInfo x) => x.id != _currentId).toList();
    if (_currentId == null || others.isEmpty) return;
    final bool ok = await showDsConfirm(
      context,
      title: 'Sign out other sessions?',
      message: 'This device stays signed in. ${others.length} other ${others.length == 1 ? 'session is' : 'sessions are'} signed out.',
      confirmLabel: 'Sign out others',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _signingOutOthers = true);
    try {
      for (final SessionInfo o in others) {
        await widget.api.revokeSession(o.id);
      }
      _snack('Signed out ${others.length} other ${others.length == 1 ? 'session' : 'sessions'}.');
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (mounted) _snack(errorText(e));
    } finally {
      if (mounted) setState(() => _signingOutOthers = false);
    }
    if (mounted) await _load();
  }

  static bool _isRecent(SessionInfo s, DateTime now) {
    final DateTime? t = s.lastUsedAt ?? s.createdAt;
    return t == null || now.difference(t).inDays < 7;
  }

  static bool _isBrowser(String ua) {
    final String u = ua.toLowerCase();
    return !u.contains('dart') && !u.contains('android') && !u.contains('iphone') && !u.contains('ios') &&
        (u.contains('windows') || u.contains('mac') || u.contains('linux') || u.contains('chrome') || u.contains('firefox') || u.contains('safari'));
  }

  /// "Used 3 h ago · signed in 12 d ago"; this device says so first.
  String _when(SessionInfo s) {
    final bool me = s.id == _currentId;
    final String used = s.lastUsedAt == null ? 'last use unknown' : 'used ${relativeTime(s.lastUsedAt)}';
    if (me) return 'This device · $used';
    final String line = s.createdAt == null ? used : '$used · signed in ${relativeTime(s.createdAt)}';
    return '${line[0].toUpperCase()}${line.substring(1)}';
  }

  Widget _row(SessionInfo s) {
    final DsColors c = DsColors.of(context);
    final bool me = s.id == _currentId;
    final String device = describeUserAgent(s.userAgent);
    return DsListRow(
      key: Key('session-${s.id}'),
      leading: DsIconTile(_isBrowser(s.userAgent) ? OrbIcons.monitor : OrbIcons.phone, size: 40, color: c.text),
      title: device,
      subtitle: _when(s),
      subtitleColor: me ? c.accentInk : null,
      minHeight: me ? 68 : 70,
      trailing: me
          ? null
          : _revoking.contains(s.id)
              ? const SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))),
                )
              : DsIconButton(
                  icon: OrbIcons.logoutLeft,
                  tooltip: 'Sign out $device',
                  onPressed: () => _revoke(s),
                ),
    );
  }

  Future<void> _logoutAll() async {
    final bool ok = await showDsConfirm(
      context,
      title: 'Log out everywhere?',
      message: 'Every device, including this one, will be signed out and '
          'will need to sign in again.',
      confirmLabel: 'Log out everywhere',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _loggingOut = true);
    try {
      await widget.api.logoutAll();
    } on SessionExpiredException {
      return;
    } catch (e) {
      if (mounted) {
        setState(() => _loggingOut = false);
        _snack(errorText(e));
      }
      return;
    }
    if (!mounted) return;
    if (widget.onSignedOut != null) {
      await widget.onSignedOut!(context);
      if (mounted) setState(() => _loggingOut = false);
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
    final List<SessionInfo>? sessions = _sessions;
    if (sessions == null) {
      return DsScreen(
        title: 'Active sessions',
        backSize: 46,
        children: <Widget>[
          LoadStateView(error: _loadError, offline: _loadCopy?.connection ?? false, title: _loadCopy?.title, onRetry: _load),
        ],
      );
    }
    final DateTime now = DateTime.now();
    final List<SessionInfo> recent = <SessionInfo>[
      ...sessions.where((SessionInfo x) => x.id == _currentId),
      ...sessions.where((SessionInfo x) => x.id != _currentId && _isRecent(x, now)),
    ];
    final List<SessionInfo> older = sessions.where((SessionInfo x) => !recent.contains(x)).toList();
    return DsScreen(
      title: 'Active sessions',
      backSize: 46,
      trailing: <Widget>[
        DsIconButton(icon: OrbIcons.refreshLoop, tooltip: 'Refresh sessions', onPressed: _load),
      ],
      actions: <Widget>[
        if (_currentId != null && sessions.any((SessionInfo x) => x.id != _currentId))
          DsBusyButton(
            label: 'Sign out other sessions',
            height: 56,
            onPressed: _signOutOthers,
            busy: _signingOutOthers,
          ),
        DsBusyButton(
          label: 'Log out everywhere',
          style: DsPillStyle.softDanger,
          onPressed: _logoutAll,
          busy: _loggingOut,
        ),
      ],
      children: <Widget>[
        const SettingsIntro('Devices signed in to your account.'),
        if (_loadError != null) DsMessage(_loadError!, topGap: 0),
        if (sessions.isEmpty)
          const DsEmptyState(icon: OrbIcons.phone, title: 'No active sessions')
        else ...<Widget>[
          if (recent.isNotEmpty) DsRowGroup(children: <Widget>[for (final SessionInfo s in recent) _row(s)]),
          if (older.isNotEmpty)
            DsRowGroup(
              children: <Widget>[
                SettingsExpandRow(
                  key: const Key('older-sessions'),
                  title: 'Older sessions (${older.length})',
                  subtitle: 'Not used for over a week',
                  minHeight: 64,
                  dividers: true,
                  children: <Widget>[for (final SessionInfo s in older) _row(s)],
                ),
              ],
            ),
          const SettingsNotice(
            'Signing a device out ends its access and its location reports at once; it needs the password typed in '
            'to come back. If a phone was stolen, change your password too.',
          ),
        ],
      ],
    );
  }
}
