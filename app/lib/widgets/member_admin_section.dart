import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screens/member_edit_screen.dart';
import '../services/member_edit_service.dart';
import '../theme/app_theme.dart';
import 'drive_kit.dart';

/// Shown on a member profile. Renders nothing unless the caller is an admin of
/// the family; admins see the member's phone (tap to copy) and an Edit button.
class MemberAdminSection extends StatefulWidget {
  const MemberAdminSection({
    super.key,
    required this.memberId,
    required this.memberName,
    this.service = const ApiMemberEditService(),
    this.onEdited,
    this.topGap = AppSpace.lg,
  });

  final String memberId;
  final String memberName;
  final MemberEditService service;

  /// Space over the card, only while there is one.
  final double topGap;

  /// Called after a successful save with the new values.
  final ValueChanged<MemberEditResult>? onEdited;

  @override
  State<MemberAdminSection> createState() => _MemberAdminSectionState();
}

class _MemberAdminSectionState extends State<MemberAdminSection> {
  MemberAdminView? _view;
  late String _name = widget.memberName;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final MemberAdminView v = await widget.service.loadAdminView(widget.memberId);
      if (mounted) setState(() => _view = v);
    } catch (_) {
      // Admin extras are optional; the profile works without them.
    }
  }

  Future<void> _edit() async {
    final MemberEditResult? r = await Navigator.of(context).push<MemberEditResult>(
      MaterialPageRoute<MemberEditResult>(
        builder: (_) => MemberEditScreen(
          memberId: widget.memberId,
          initialName: _name,
          initialPhone: _view?.phone,
          service: widget.service,
        ),
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      _name = r.name;
      _view = MemberAdminView(isAdmin: true, phone: r.phone);
    });
    widget.onEdited?.call(r);
  }

  Future<void> _copy(String phone) async {
    await Clipboard.setData(ClipboardData(text: phone));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Phone number copied')));
  }

  @override
  Widget build(BuildContext context) {
    final MemberAdminView? v = _view;
    if (v == null || !v.isAdmin) return const SizedBox.shrink();
    final String? phone = v.phone;
    return Padding(
      padding: EdgeInsets.only(top: widget.topGap),
      child: PlainRows(
        children: <Widget>[
          PlainRow(
            minHeight: 60,
            icon: OrbIcons.call,
            title: phone ?? 'Not set',
            subtitle: phone == null ? 'Phone' : 'Phone · tap to copy',
            trailing: phone == null
                ? null
                : Icon(OrbIcons.copyBack, size: 18, color: DsColors.of(context).muted),
            onTap: phone == null ? null : () => _copy(phone),
          ),
          PlainRow(
            minHeight: 60,
            icon: OrbIcons.pencil,
            title: 'Edit $_name',
            subtitle: 'Name and phone',
            chevron: true,
            onTap: _edit,
          ),
        ],
      ),
    );
  }
}
