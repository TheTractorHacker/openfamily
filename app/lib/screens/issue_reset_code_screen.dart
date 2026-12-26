import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/security_models.dart';
import '../services/security_api.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import 'security_widgets.dart';
import '../services/error_copy.dart';

/// Family admins issue a one-time password reset code for a member.
class IssueResetCodeScreen extends StatefulWidget {
  const IssueResetCodeScreen({
    super.key,
    required this.selfId,
    this.api = const ApiSecurityApi(),
  });

  final String selfId;
  final SecurityApi api;

  @override
  State<IssueResetCodeScreen> createState() => _IssueResetCodeScreenState();
}

class _IssueResetCodeScreenState extends State<IssueResetCodeScreen> {
  List<ResettableMember>? _members;
  String? _loadError;
  ErrorCopy? _loadCopy;
  String? _issuingFor;
  ResetCodeResult? _result;
  String? _resultName;
  String? _error;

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
      final List<ResettableMember> all = await widget.api.listFamilyMembers();
      if (!mounted) return;
      setState(() => _members = all.where((m) => m.id != widget.selfId).toList());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = errorText(e);
        _loadCopy = describeError(e);
      });
    }
  }

  Future<void> _issue(ResettableMember m) async {
    final bool ok = await showDsConfirm(
      context,
      title: 'Issue a reset code for ${m.name}?',
      message: 'Any earlier unused code for this person stops working. Anyone '
          'with the code can set a new password, so share it privately.',
      confirmLabel: 'Issue code',
    );
    if (!ok || !mounted) return;
    setState(() {
      _issuingFor = m.id;
      _error = null;
    });
    try {
      final ResetCodeResult r = await widget.api.issueMemberResetCode(m.id);
      if (!mounted) return;
      setState(() {
        _result = r;
        _resultName = m.name;
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _issuingFor = null);
    }
  }

  static String _role(String r) => r.isEmpty ? r : '${r[0].toUpperCase()}${r.substring(1)}';

  @override
  Widget build(BuildContext context) {
    const String title = 'Password reset code';
    final List<ResettableMember>? members = _members;
    if (members == null) {
      return DsScreen(
        title: title,
        body: _loadError == null
            ? null
            : LoadStateView(error: _loadError, offline: _loadCopy?.connection ?? false, title: _loadCopy?.title, onRetry: _load),
        children: const <Widget>[DsSkeletonList(rows: 4)],
      );
    }
    return DsScreen(
      title: title,
      children: <Widget>[
        const CircleHeading('Help someone get back in'),
        const CircleNote(
          'If someone forgot their password, give them a one-time code. They enter it under "Have a reset code?" on the '
          'log-in screen.',
        ),
        if (_error != null) DsMessage(_error!, topGap: 0),
        if (_result != null) ...<Widget>[
          _resultCard(_result!),
          const DsNotice(
            tone: DsNoticeTone.warning,
            icon: OrbIcons.warningPlain,
            lineHeight: 19 / 13,
            title: 'Share it privately',
            message: 'Anyone with the code can set a new password. A new code stops any earlier unused code for that person.',
          ),
        ],
        if (members.isEmpty) ...<Widget>[
          const DsGap(32),
          const DsEmptyState(
            icon: OrbIcons.people,
            title: 'No other members yet',
            message: 'Invite someone to your family and they will show up here.',
          ),
        ] else ...<Widget>[
          ...circleSection('Family members'),
          DsRowGroup(
            metrics: DsRowMetrics.roomy,
            children: <Widget>[
              for (final ResettableMember m in members)
                DsListRow(
                  leading: CirclePersonAvatar(id: m.id, name: m.name),
                  title: m.name,
                  subtitle: _role(m.role),
                  trailing: _issuingFor == m.id
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                      : DsButton.small(
                          padding: kCircleSmallPadding,
                          label: 'New code',
                          semanticLabel: 'New code for ${m.name}',
                          onPressed: _issuingFor == null ? () => _issue(m) : null,
                        ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _resultCard(ResetCodeResult r) {
    final DsColors c = DsColors.of(context);
    final String until = r.expiresAt == null ? 'in about 30 minutes' : 'at ${circleClock(context, r.expiresAt!)}';
    return Semantics(
      container: true,
      liveRegion: true,
      child: DsCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: dsSpaced(<Widget>[
            Text('Code for $_resultName', style: AppType.heading.copyWith(fontSize: 17, height: 22 / 17, color: c.text)),
            DsWell(
              radius: AppRadius.button,
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.s10 + 1, AppSpace.s10 + 1, AppSpace.s10 + 1),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Semantics(
                      label: 'Reset code',
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: SelectableText(
                          r.code,
                          maxLines: 1,
                          style: AppType.mono
                              .copyWith(fontSize: 24, height: 32 / 24, fontWeight: FontWeight.w700, letterSpacing: 2, color: c.text),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.s10),
                  DsButton.small(
                    label: 'Copy',
                    semanticLabel: 'Copy Reset code',
                    style: DsPillStyle.filled,
                    fontSize: 14,
                    padding: AppSpace.lg,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: r.code));
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reset code copied')));
                      }
                    },
                  ),
                ],
              ),
            ),
            CircleNote('Works once. Expires $until.', color: c.textSecondary),
            if (r.smsNote != null) CircleNote(r.smsNote!, color: c.textSecondary),
          ], AppSpace.md),
        ),
      ),
    );
  }
}
