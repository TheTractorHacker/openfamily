import 'package:flutter/material.dart';

import '../models/emergency_contact.dart';
import '../services/api_client.dart';
import '../services/contact_picker.dart';
import '../services/emergency_contact_service.dart';
import '../services/server_features.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/safety_kit.dart';
import 'alerts_history_screen.dart';

/// The Safety screen. Manages emergency contacts (who receive SOS alerts).
///
/// Contacts are picked from the phone's address book and stored on the
/// server so they survive leaving this screen.
class SafetyScreen extends StatefulWidget {
  const SafetyScreen({
    super.key,
    this.contactService,
    this.contactPicker,
    this.smsConfigured,
  });

  final EmergencyContactService? contactService;
  final ContactPicker? contactPicker;

  /// When null, uses [ServerFeatures.smsConfigured].
  final bool? smsConfigured;

  @override
  State<SafetyScreen> createState() => _SafetyScreenState();
}

class _SafetyScreenState extends State<SafetyScreen> {
  late final EmergencyContactService _service;
  late final ContactPicker _picker;

  List<EmergencyContact>? _contacts;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _service = widget.contactService ?? EmergencyContactService();
    _picker = widget.contactPicker ?? NativeContactPicker();
    if (_smsConfigured) {
      _load();
    }
  }

  bool get _smsConfigured =>
      widget.smsConfigured ?? ServerFeatures.instance.smsConfigured;

  Future<void> _load() async {
    setState(() {
      _contacts = null;
      _error = null;
    });
    try {
      final List<EmergencyContact> contacts = await _service.list();
      if (!mounted) return;
      setState(() => _contacts = contacts);
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _errorMessage(e,
          fallback: 'Couldn\'t load emergency contacts. Please try again.'));
    }
  }

  String _errorMessage(Object e, {required String fallback}) {
    if (e is ApiException) return e.message;
    return fallback;
  }

  Future<void> _addFromPhone() async {
    if (_saving) return;
    try {
      final PickedPhoneContact? picked = await _picker.pickPhoneContact();
      if (picked == null || !mounted) return;

      final String? phone = await _phoneForPickedContact(picked);
      if (phone == null || !mounted) return;

      await _saveContact(name: picked.name, phone: phone);
    } on ContactHasNoPhoneException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('That contact has no phone number.'),
        ),
      );
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _errorMessage(e, fallback: 'Couldn\'t open your contacts.'),
          ),
        ),
      );
    }
  }

  /// Picks which number to save when the address-book entry has several.
  Future<String?> _phoneForPickedContact(PickedPhoneContact picked) async {
    final String? selected = picked.selectedPhone;
    if (selected != null && selected.isNotEmpty) return selected;
    if (picked.phones.length == 1) return picked.phones.first;
    return showDsSheet<String>(
      context,
      builder: (BuildContext context) => DsSheet(
        children: <Widget>[
          SheetTitle('Which number for ${picked.name}?'),
          const BodyText.note('SOS texts go to the number you pick.'),
          SheetRows(
            children: <Widget>[
              for (final String phone in picked.phones)
                DsListRow(
                  leading: DsIconTile(OrbIcons.call, size: 40, color: DsColors.of(context).accentInk),
                  title: phone,
                  subtitleWidget: kTitleOnly,
                  chevron: true,
                  onTap: () => Navigator.of(context).pop(phone),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _addManually() async {
    if (_saving) return;
    final _DraftContact? draft = await showDsDialog<_DraftContact>(
      context,
      builder: (BuildContext context) => const _ManualContactDialog(),
    );
    if (draft == null || !mounted) return;
    await _saveContact(name: draft.name, phone: draft.phone);
  }

  Future<void> _saveContact({
    required String name,
    required String phone,
  }) async {
    setState(() => _saving = true);
    try {
      final EmergencyContact created = await _service.add(
        name: name,
        phone: phone,
      );
      if (!mounted) return;
      setState(() {
        _contacts = <EmergencyContact>[...?_contacts, created];
      });
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _errorMessage(
              e,
              fallback: 'Couldn\'t save that contact. Please try again.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      } else {
        _saving = false;
      }
    }
  }

  Future<void> _removeContact(EmergencyContact contact) async {
    final bool confirmed = await confirmDialog(
      context,
      title: 'Remove contact?',
      message: 'Stop sending SOS alerts to ${contact.name}?',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _service.delete(contact.id);
      if (!mounted) return;
      setState(() {
        _contacts = _contacts!
            .where((EmergencyContact c) => c.id != contact.id)
            .toList();
      });
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _errorMessage(
              e,
              fallback: 'Couldn\'t remove that contact. Please try again.',
            ),
          ),
        ),
      );
    }
  }

  /// The server allows this many.
  static const int _max = 10;

  @override
  Widget build(BuildContext context) {
    const String title = 'Emergency contacts';
    final List<Widget> trailing = <Widget>[
      DsIconButton(
        icon: OrbIcons.clock,
        tooltip: 'Alert history',
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const AlertsHistoryScreen()),
        ),
      ),
    ];
    final DsColors c = DsColors.of(context);
    if (!_smsConfigured) {
      return CenteredScreen(
        title: title,
        trailing: trailing,
        lift: 48,
        center: CenterMessage(
          icon: OrbIcons.chatAlert,
          iconBox: 88,
          iconSize: 40,
          color: c.warningAccent,
          fill: c.warningSoft,
          title: 'Text alerts are not set up',
          titleSize: 22,
          titleTop: 0,
          messageWidth: 310,
          message: 'Emergency contacts get SOS by text message. This server '
              'has not set up SMS yet, so those contacts **would not be notified**.',
        ),
      );
    }
    if (_error != null) {
      return DsScreen(
        title: title,
        trailing: trailing,
        body: DsErrorState(
          icon: OrbIcons.cloudOff,
          title: 'Could not load contacts',
          message: _error!,
          onRetry: _load,
        ),
      );
    }
    final List<EmergencyContact>? contacts = _contacts;
    if (contacts == null) {
      return DsScreen(
        title: title,
        trailing: trailing,
        body: const Padding(
          padding: EdgeInsets.all(AppSpace.lg),
          child: DsSkeletonList(rows: 3),
        ),
      );
    }
    final bool canAdd = !_saving && contacts.length < _max;
    return DsScreen(
      title: title,
      trailing: trailing,
      actions: <Widget>[
        DsPillButton(
          label: 'Choose from contacts',
          height: 56,
          onPressed: canAdd ? _addFromPhone : null,
        ),
        DsPillButton.secondary(
          label: 'Type a name and number',
          onPressed: canAdd ? _addManually : null,
        ),
      ],
      children: <Widget>[
        const BodyText('They get your SOS by text message, with your location. '
            'They do not need the app or to be in your circle.'),
        SectionLine('Your contacts', trailing: '${contacts.length} of $_max'),
        if (contacts.isEmpty)
          const DsCard(
            child: BodyText('No emergency contacts yet. Choose someone from your phone.'),
          )
        else
          DsRowGroup(
            metrics: DsRowMetrics.event,
            children: <Widget>[
              for (final EmergencyContact p in contacts)
                DsListRow(
                  leading: DsIconTile(OrbIcons.person, size: 40, color: c.muted),
                  title: p.name,
                  subtitle: dsMeta(<String>[p.phone, p.relation]),
                  trailing: DsIconButton(
                    icon: OrbIcons.trash,
                    tooltip: 'Remove ${p.name}',
                    plain: true,
                    onPressed: () => _removeContact(p),
                  ),
                ),
            ],
          ),
        if (contacts.length >= _max)
          const BodyText.note('You have added the most contacts allowed ($_max).'),
      ],
    );
  }
}

class _DraftContact {
  const _DraftContact({required this.name, required this.phone});

  final String name;
  final String phone;
}

class _ManualContactDialog extends StatefulWidget {
  const _ManualContactDialog();

  @override
  State<_ManualContactDialog> createState() => _ManualContactDialogState();
}

class _ManualContactDialogState extends State<_ManualContactDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  String? _nameError;
  String? _phoneError;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    final String name = _name.text.trim();
    final String phone = _phone.text.trim();
    setState(() {
      _nameError = name.isEmpty ? 'Enter a name' : null;
      _phoneError = EmergencyContact.looksLikePhone(phone)
          ? null
          : 'Enter a valid phone number';
    });
    if (name.isEmpty || !EmergencyContact.looksLikePhone(phone)) return;
    Navigator.of(context).pop(_DraftContact(name: name, phone: phone));
  }

  @override
  Widget build(BuildContext context) {
    return DsDialog(
      title: 'Add emergency contact',
      titleStyle: AppType.heading,
      actionsInRow: true,
      actions: <Widget>[
        DsPillButton.secondary(
          label: 'Cancel',
          height: 48,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DsPillButton(label: 'Add', height: 48, onPressed: _submit),
      ],
      children: <Widget>[
        DsTextField(
          label: 'Name',
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          errorText: _nameError,
        ),
        DsTextField(
          label: 'Phone',
          controller: _phone,
          keyboardType: TextInputType.phone,
          errorText: _phoneError,
        ),
      ],
    );
  }
}
