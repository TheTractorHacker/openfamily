import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/trusted_server_screen.dart' show kTrustedServerWarning;
import '../theme/app_theme.dart';
import 'ds/ds.dart';
import 'onboarding_ui.dart';

/// Remembers, per circle, that this person dismissed the trusted-server prompt.
class TrustedServerPromptStore {
  const TrustedServerPromptStore();
  static String _key(String circleId) => 'trusted_server_prompt_dismissed_$circleId';

  Future<bool> dismissed(String circleId) async =>
      (await SharedPreferences.getInstance()).getBool(_key(circleId)) ?? false;

  Future<void> dismiss(String circleId) async =>
      (await SharedPreferences.getInstance()).setBool(_key(circleId), true);
}

/// A dismissible notice on a Private circle: the admin recommends trusting the
/// server and this person has not allowed it yet. It only LEADS to the Server
/// processing screen; nothing is ever signed or consented from here.
class TrustedServerPrompt extends StatelessWidget {
  const TrustedServerPrompt({super.key, required this.onOpen, required this.onDismiss});
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      label: 'Notice: your server admin suggests trusting the server',
      child: Container(
        key: const Key('trusted-server-prompt'),
        margin: const EdgeInsets.only(bottom: AppSpace.md),
        decoration: BoxDecoration(
          color: c.warningSoft,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: c.warningBorder),
        ),
        child: Stack(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(AppSpace.s14),
              child: DsSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Icon(OrbIcons.server, size: 20, color: c.warningAccent),
                        const SizedBox(width: AppSpace.s10),
                        Expanded(
                          child: Text(
                            'Your server admin suggests trusting the server',
                            style: AppType.text.copyWith(height: 1.4, fontWeight: FontWeight.w700, color: c.warningText),
                          ),
                        ),
                        const SizedBox(width: AppSpace.s10),
                        // Room for the cross, which lies over the corner.
                        const SizedBox(width: 34, height: 32),
                      ],
                    ),
                    const SizedBox(height: AppSpace.s10),
                    DsParagraph(
                      'Nothing has changed and nothing is shared: the server cannot read your data unless you allow it. If you want '
                      'it to, you decide for your own data on the Server processing screen and confirm it there. You can say no and '
                      'keep your data on your phone.',
                      small: true,
                      color: c.warningText,
                    ),
                    const SizedBox(height: AppSpace.s10),
                    DsButton(
                      key: const Key('trusted-server-prompt-open'),
                      label: 'Review',
                      height: 44,
                      fontSize: 14,
                      radius: AppRadius.button,
                      onPressed: onOpen,
                    ),
                  ],
                ),
              ),
            ),
            // Over the whole card, not in the title row: there Flutter would drop every touch
            // outside the room the row gives it.
            PositionedDirectional(
              top: 2,
              end: 4,
              child: DsIconButton(
                key: const Key('trusted-server-prompt-dismiss'),
                plain: true,
                icon: OrbIcons.closeW20,
                iconSize: 18,
                color: c.warningText,
                tooltip: 'Dismiss',
                onPressed: onDismiss,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum PrivateModeChoice { trusted, strict }

/// Turn-on dialog for a Private circle when the admin recommends trusting the
/// server. "Server can read (trusted)" is preselected but only as a
/// recommendation; the honest warning is shown and strict end-to-end is one tap.
/// Choosing trusted still sends NO consent: the person is taken to the Trusted
/// server screen afterwards, where each member must allow it explicitly.
class PrivateModeChoiceDialog extends StatefulWidget {
  const PrivateModeChoiceDialog({super.key});

  @override
  State<PrivateModeChoiceDialog> createState() => _PrivateModeChoiceDialogState();
}

class _PrivateModeChoiceDialogState extends State<PrivateModeChoiceDialog> {
  PrivateModeChoice _choice = PrivateModeChoice.trusted;

  static const List<(String, String)> _parts = <(String, String)>[
    (
      'Encrypted on each phone',
      'Live positions, history, places, arrivals and departures, the position in check-ins and SOS, and chat. The server '
          'only stores and forwards ciphertext and cannot read where anyone is.',
    ),
    ('Still visible to the server', 'Who is in the circle, when phones are online and how often they upload.'),
    (
      'What changes',
      'If you keep data on your phone, it calculates your trips and reports (more battery and data, may arrive late). '
          'The server\'s admin map, Dawarich export and place alerts only work for members who allow server processing. '
          'SOS reaches your circle, but the server and any SMS contact cannot be told the position.',
    ),
    (
      'Optional later',
      'An admin can turn on server processing (Encryption keys > this circle > Server processing). Each member decides '
          'for themselves; the server operator can read the data of those who allow it. Nobody can opt in another member.',
    ),
    (
      'Existing data',
      'Existing places are re-encrypted and the server copies deleted. Location history the server already holds stays '
          'until each person deletes it in their settings. Every member needs the latest app and an approved phone. If '
          'every phone and the recovery phrase are lost, encrypted data cannot be recovered.',
    ),
  ];

  Widget _option(Key key, PrivateModeChoice value, String title, String subtitle) => RadioCard(
        key: key,
        title: title,
        subtitle: subtitle,
        selected: _choice == value,
        onTap: () => setState(() => _choice = value),
      );

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsDialog(
      title: 'Make this a private circle?',
      insetPadding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.xxl),
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xl, AppSpace.lg, AppSpace.md),
      gap: AppSpace.s10,
      actions: <Widget>[
        DsButton(key: const Key('choice-confirm'), label: 'Turn on', onPressed: () => Navigator.of(context).pop(_choice)),
        DsButton.text(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
      ],
      children: <Widget>[
        for (final (String title, String text) in _parts)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              DsTitle(title, style: AppType.label.copyWith(height: AppType.normalLine)),
              const SizedBox(height: AppSpace.xxs),
              DsParagraph(text, small: true, color: c.textSecondary),
            ],
          ),
        _option(const Key('choice-trusted'), PrivateModeChoice.trusted, 'Server can read (trusted)', 'Recommended by your server admin'),
        _option(const Key('choice-strict'), PrivateModeChoice.strict, 'Strict end-to-end encryption', 'The server can never read this circle'),
        if (_choice == PrivateModeChoice.trusted) ...<Widget>[
          DsNotice(
            tone: DsNoticeTone.warning,
            icon: OrbIcons.warningSlim,
            child: ExactLines(
              lineHeight: MediaQuery.textScalerOf(context).scale(13) * 1.5,
              child: const Text(kTrustedServerWarning, key: Key('choice-warning')),
            ),
          ),
          const DsParagraph(
            'Choosing this does not allow anything yet. Next you review it on the Server processing screen, and every member '
            'decides for their own data there, on their own phone.',
            small: true,
          ),
        ],
      ],
    );
  }
}
