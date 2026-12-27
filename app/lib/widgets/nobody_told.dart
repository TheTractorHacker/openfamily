import 'dart:async';

import 'package:flutter/material.dart';

import '../models/emergency_contact.dart';
import '../screens/alert_status_screen.dart' show EmergencyCallButton;
import '../services/alert_reach.dart';
import '../services/alert_service.dart';
import '../services/emergency_contact_service.dart';
import '../services/offline/sos_sms_fallback.dart';
import '../services/person_launcher.dart';
import '../theme/app_theme.dart';
import 'ds/ds.dart';
import 'safety_kit.dart';

/// The ways to reach someone without the app, for when an alert reached nobody: call or text the saved emergency
/// contacts from this phone. Shows nothing until they are loaded, and says so when there are none.
class EmergencyContactOffers extends StatefulWidget {
  const EmergencyContactOffers({super.key, required this.smsText, this.lat, this.lon, this.loadContacts, this.launcher});

  /// The first words of the text message; the position is added to it.
  final String smsText;
  final double? lat;
  final double? lon;

  /// Test seams.
  final Future<List<EmergencyContact>> Function()? loadContacts;
  final UriLauncher? launcher;

  @override
  State<EmergencyContactOffers> createState() => _EmergencyContactOffersState();
}

class _EmergencyContactOffersState extends State<EmergencyContactOffers> {
  List<EmergencyContact>? _contacts;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final List<EmergencyContact> all = await (widget.loadContacts ?? EmergencyContactService().list)();
      if (mounted) {
        setState(() => _contacts = all.where((EmergencyContact c) => cleanPhoneNumber(c.phone).isNotEmpty).toList());
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _open(Uri uri, String failure) async {
    final bool ok = await (widget.launcher ?? launchPersonUri)(uri);
    if (!ok && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failure)));
  }

  Future<void> _call() async {
    final List<EmergencyContact> all = _contacts!;
    EmergencyContact? who = all.length == 1 ? all.single : null;
    if (who == null) {
      final String? id = await showDsPicker<String>(
        context,
        title: 'Call who?',
        options: <String, String>{for (final EmergencyContact c in all) c.id: c.name.isEmpty ? c.phone : c.name},
        selected: null,
      );
      for (final EmergencyContact c in all) {
        if (c.id == id) who = c;
      }
    }
    if (who == null || !mounted) return;
    await _open(
      Uri(scheme: 'tel', path: cleanPhoneNumber(who.phone)),
      'Could not open the phone app. Call ${who.phone} yourself.',
    );
  }

  void _text() {
    final Uri? uri = buildSosSmsUri(_contacts!, lat: widget.lat, lon: widget.lon, opening: widget.smsText);
    if (uri != null) unawaited(_open(uri, 'Could not open your messages app. Text your contacts yourself.'));
  }

  @override
  Widget build(BuildContext context) {
    final List<EmergencyContact>? all = _contacts;
    if (all == null && !_failed) return const SizedBox.shrink();
    if (all == null || all.isEmpty) {
      return BodyText.note(
        _failed
            ? 'Your emergency contacts could not be loaded. Call or text someone you trust.'
            : 'You have no emergency contacts saved. Call or text someone you trust.',
      );
    }
    final String name = all.length == 1 ? all.single.name : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        DsPillButton.secondary(
          key: const ValueKey<String>('nobody-call-contact'),
          label: name.isEmpty ? 'Call an emergency contact' : 'Call $name',
          onPressed: _call,
        ),
        const SizedBox(height: AppSpace.s10),
        DsPillButton.secondary(
          key: const ValueKey<String>('nobody-text-contacts'),
          label: 'Text my emergency contacts',
          onPressed: _text,
        ),
      ],
    );
  }
}

/// The page after an alert that nobody received: it says so and offers the ways to reach someone without the app.
/// [reason] is the server's own sentence when it refused the alert (the sender is in no circle).
class NobodyToldPage extends StatelessWidget {
  const NobodyToldPage({
    super.key,
    required this.pageTitle,
    required this.smsText,
    this.reason,
    this.lat,
    this.lon,
    this.dialer = const EmergencyDialer(),
    this.footer = const <Widget>[],
    this.loadContacts,
    this.launcher,
  });

  static const String title = 'Nobody was told';

  final String pageTitle;
  final String smsText;
  final String? reason;
  final double? lat;
  final double? lon;
  final EmergencyDialer dialer;

  /// The ways on from here, under the offers.
  final List<Widget> footer;
  final Future<List<EmergencyContact>> Function()? loadContacts;
  final UriLauncher? launcher;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool small = MediaQuery.textScalerOf(context).scale(10) > 12 || MediaQuery.sizeOf(context).height < 640;
    return CenteredScreen(
      title: pageTitle,
      showBack: false,
      backSize: 46,
      keepActions: true,
      actions: <Widget>[
        EmergencyCallButton(
          dialer: dialer,
          onPressed: () async {
            final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
            if (!await dialer.dial()) {
              messenger.showSnackBar(const SnackBar(
                content: Text('Could not open the phone app. Dial your local emergency number yourself.'),
              ));
            }
          },
        ),
        EmergencyContactOffers(smsText: smsText, lat: lat, lon: lon, loadContacts: loadContacts, launcher: launcher),
        ...footer,
      ],
      center: CenterMessage(
        key: const ValueKey<String>('nobody-told'),
        icon: OrbIcons.warningW20,
        iconBox: small ? 56 : 96,
        iconSize: small ? 28 : 48,
        color: c.dangerLink,
        fill: c.danger.withValues(alpha: 0.18),
        live: true,
        title: title,
        message: reason == null || reason!.trim().isEmpty
            ? 'There is nobody in your circles who can get this alert right now.'
            : serverSentence(reason!),
        children: const <Widget>[
          BodyText('Emergency services were **not** contacted.', center: true, maxWidth: 300),
        ],
      ),
    );
  }
}
