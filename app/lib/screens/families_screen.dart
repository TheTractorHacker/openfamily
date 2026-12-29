import 'dart:async';

import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/family_service.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import 'invite_screen.dart';
import 'join_circle_screen.dart';
import 'app_shell.dart';

class _FamilyMember {
  const _FamilyMember({
    required this.id,
    required this.name,
    required this.role,
  });

  final String id;
  final String name;
  final String role;
}

/// Settings destination for the caller's family: rename, invite, roles, leave.
class FamiliesScreen extends StatefulWidget {
  const FamiliesScreen({super.key});

  @override
  State<FamiliesScreen> createState() => _FamiliesScreenState();
}

class _FamiliesScreenState extends State<FamiliesScreen> {
  final FamilyService _familyService = FamilyService();
  FamilyInfo? _family;
  List<_FamilyMember> _members = <_FamilyMember>[];
  bool _loading = true;
  String? _error;
  bool _busy = false;

  bool get _isAdmin => _family?.role == 'admin';

  int get _adminCount =>
      _members.where((_FamilyMember m) => m.role == 'admin').length;

  bool get _isLastAdmin => _isAdmin && _adminCount <= 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final FamilyInfo family = await _familyService.fetchFamily();
      final dynamic raw = await ApiClient.get('/family/members');
      final List<_FamilyMember> members = <_FamilyMember>[];
      if (raw is List) {
        for (final dynamic row in raw) {
          if (row is! Map<String, dynamic>) continue;
          members.add(
            _FamilyMember(
              id: row['id'] as String? ?? '',
              name: row['name'] as String? ?? 'Member',
              role: row['role'] as String? ?? 'member',
            ),
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _family = family;
        _members = members;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _family = null;
        _members = <_FamilyMember>[];
        _error = e.status == 404 ? null : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load your family.';
      });
    }
  }

  Future<void> _rename() async {
    final FamilyInfo? family = _family;
    if (family == null || !_isAdmin) return;
    // Capture the draft in a local so we don't dispose a TextEditingController
    // while the dialog's exit transition and IME are still running.
    String draft = family.name;
    final String? name = await showDsDialog<String>(
      context,
      builder: (BuildContext context) => DsDialog(
        title: 'Rename family',
        titleStyle: AppType.heading,
        actionsInRow: true,
        actions: <Widget>[
          DsButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.of(context).pop()),
          DsButton(label: 'Save', height: 48, onPressed: () => Navigator.of(context).pop(draft.trim())),
        ],
        children: <Widget>[
          DsTextField(
            label: 'Family name',
            initialValue: family.name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            onChanged: (String value) => draft = value,
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (name == null || name.isEmpty || name == family.name) return;
    setState(() => _busy = true);
    try {
      await ApiClient.renameFamily(name);
      if (!mounted) return;
      setState(() {
        _family = FamilyInfo(name: name, role: family.role, userId: family.userId);
        _busy = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack('Could not rename the family.');
    }
  }

  Future<void> _setRole(_FamilyMember member, String role) async {
    if (role == member.role || !_isAdmin) return;
    setState(() => _busy = true);
    try {
      await ApiClient.updateMemberRole(member.id, role);
      if (!mounted) return;
      setState(() {
        _members = _members
            .map(
              (_FamilyMember m) => m.id == member.id
                  ? _FamilyMember(id: m.id, name: m.name, role: role)
                  : m,
            )
            .toList();
        _busy = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack('Could not change that role.');
    }
  }

  Future<void> _leave() async {
    if (_isLastAdmin) {
      _snack('Make someone else an admin before you leave.');
      return;
    }
    final bool confirmed = await showDsConfirm(
      context,
      title: 'Leave this family?',
      message: 'You will stop sharing location with this family. You can join another family with an invite code, or '
          'create a new one.',
      confirmLabel: 'Leave',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await ApiClient.leaveFamily();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const AppShell()),
        (route) => false,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack('Could not leave the family.');
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  String _roleLabel(String role) {
    switch (role) {
      case 'admin':
        return 'Admin';
      case 'child':
        return 'Child';
      default:
        return 'Member';
    }
  }

  Future<void> _create() async {
    String draft = '';
    final String? name = await showDsDialog<String>(
      context,
      builder: (BuildContext context) => DsDialog(
        title: 'Create a family',
        titleStyle: AppType.heading,
        actionsInRow: true,
        actions: <Widget>[
          DsButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.of(context).pop()),
          DsButton(label: 'Create', height: 48, onPressed: () => Navigator.of(context).pop(draft.trim())),
        ],
        children: <Widget>[
          DsTextField(
            label: 'Family name (optional)',
            hint: 'My Family',
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            onChanged: (String value) => draft = value,
          ),
        ],
      ),
    );
    if (name == null) return;
    try {
      await ApiClient.createFamily(name.isEmpty ? 'My Family' : name);
      if (mounted) unawaited(_load());
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    }
  }

  Future<void> _join() async {
    final bool? joined = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const JoinCircleScreen()),
    );
    if (joined == true && mounted) unawaited(_load());
  }

  Future<void> _pickRole(_FamilyMember m) async {
    final String? role = await showDsPicker<String>(
      context,
      title: 'Role of ${m.name}',
      selected: m.role,
      options: const <String, String>{'admin': 'Admin', 'member': 'Member', 'child': 'Child'},
    );
    if (role != null && mounted) await _setRole(m, role);
  }

  @override
  Widget build(BuildContext context) {
    final FamilyInfo? family = _family;
    if (_loading || _error != null) {
      return DsScreen(
        title: 'Family',
        body: _loading
            ? const DsSkeletonList(rows: 4)
            : DsErrorState(title: 'Could not load your family', message: _error!, onRetry: _load),
      );
    }
    if (family == null) return _noFamily();
    return DsScreen(
      title: 'Family',
      onRefresh: _load,
      actions: <Widget>[
        if (_isAdmin) ...<Widget>[
          DsButton(
            label: 'Invite someone',
            icon: OrbIcons.personAddLow,
            height: 52,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => InviteScreen(circleName: family.name)),
            ),
          ),
          const CircleNote('Share a code so they can join.', center: true, line: 18),
        ],
      ],
      children: <Widget>[
        DsRowGroup(
          metrics: DsRowMetrics.roomy,
          children: <Widget>[
            DsListRow(
              leading: circleTile(context, OrbIcons.people, tone: DsTileTone.accent),
              title: family.name,
              subtitle: switch (family.role) {
                'admin' => 'You are an admin',
                'child' => 'Child',
                _ => 'Member',
              },
              trailing: _isAdmin
                  ? CircleSquareButton(icon: OrbIcons.pencil, tooltip: 'Rename family', onPressed: _busy ? null : _rename)
                  : null,
            ),
          ],
        ),
        ...circleSection('Members and roles'),
        if (_members.isEmpty)
          const CircleNote('No members to show. Pull down to refresh.')
        else
          DsRowGroup(
            metrics: DsRowMetrics.roomy,
            children: <Widget>[
              for (final _FamilyMember m in _members)
                DsListRow(
                  leading: CirclePersonAvatar(id: m.id, name: m.name, you: m.id == family.userId),
                  title: m.name,
                  subtitle: m.id == family.userId ? 'You' : null,
                  trailing: _isAdmin
                      ? _RoleButton(
                          name: m.name,
                          role: _roleLabel(m.role),
                          onTap: _busy ? null : () => _pickRole(m),
                        )
                      : DsBadge(_roleLabel(m.role)),
                ),
            ],
          ),
        ...circleSection('Leave'),
        DsRowGroup(
          metrics: DsRowMetrics.roomy,
          children: <Widget>[
            if (_isLastAdmin)
              const _LeaveBlockedRow('Make someone else an admin before you leave.')
            else if (family.role == 'child' && _members.any((_FamilyMember m) => m.role == 'admin'))
              const _LeaveBlockedRow('Ask a family admin to remove you from the family.')
            else
              DsListRow(
                leading: circleTile(context, OrbIcons.logout, tone: DsTileTone.danger),
                title: 'Leave family',
                destructive: true,
                onTap: _busy ? null : _leave,
              ),
          ],
        ),
      ],
    );
  }

  Widget _noFamily() {
    final DsColors c = DsColors.of(context);
    return DsScreen(
      title: 'Family',
      actions: <Widget>[
        DsButton(label: 'Create a family', icon: OrbIcons.plus, height: 52, onPressed: _create),
        DsButton.secondary(label: 'Join with a code', icon: OrbIcons.key, onPressed: _join),
      ],
      children: <Widget>[
        const DsGap(120),
        const Center(child: DsHeroIcon(OrbIcons.people, size: 72, iconSize: 32, round: false)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.s10),
          child: Text(
            'You are not in a family yet',
            textAlign: TextAlign.center,
            style: AppType.pageTitle.copyWith(fontSize: 22, height: 28 / 22, color: c.text),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.s10),
          child: Text(
            'Create a family to invite people, or join one with a code.',
            textAlign: TextAlign.center,
            style: AppType.text.copyWith(color: c.muted),
          ),
        ),
      ],
    );
  }
}

/// The role of a member with a small arrow: 44 dp, opens the picker.
class _RoleButton extends StatelessWidget {
  const _RoleButton({required this.name, required this.role, required this.onTap});

  final String name;
  final String role;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => DsButton.small(
        label: role,
        semanticLabel: 'Role of $name, $role',
        padding: 13,
        trailing: Icon(OrbIcons.chevronDownW20, size: 16, color: DsColors.of(context).muted),
        onPressed: onTap,
      );
}

/// "Leave family" while the caller is the only admin: grey, and says what to do first.
class _LeaveBlockedRow extends StatelessWidget {
  const _LeaveBlockedRow(this.reason);

  final String reason;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    const DsRowMetrics m = DsRowMetrics.roomy;
    return MergeSemantics(
      child: Semantics(
        button: true,
        enabled: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: DsRowScope.maybeOf(context)!.inset, vertical: m.vertical),
          child: Row(
            children: <Widget>[
              if (!DsListRow.compactFor(context)) ...<Widget>[
                DsIconTile(OrbIcons.logout, color: c.faint),
                const SizedBox(width: AppSpace.md),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Leave family', style: m.title.copyWith(color: c.faint)),
                    SizedBox(height: m.gap),
                    Text(reason, style: m.detail.copyWith(color: c.muted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
