import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'ds/ds.dart';

/// "Make this a private circle?": what is encrypted, what the server still sees, what changes
/// and what cannot be undone. Pops true only on "Turn on".
class PrivateCircleDialog extends StatelessWidget {
  const PrivateCircleDialog({super.key});

  static Future<bool> show(BuildContext context) async =>
      await showDsDialog<bool>(context, builder: (_) => const PrivateCircleDialog()) == true;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final TextStyle words = AppType.secondary.copyWith(height: 19 / 13, color: c.textSecondary);
    Widget part(String title, Widget body) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(
              header: true,
              child: Text(title, style: AppType.text.copyWith(height: 20 / 14, fontWeight: FontWeight.w600, color: c.text)),
            ),
            const SizedBox(height: 6),
            body,
          ],
        );
    return DsDialog(
      title: 'Make this a private circle?',
      actionsGap: AppSpace.s10,
      actions: <Widget>[
        DsButton(label: 'Turn on', height: 52, onPressed: () => Navigator.of(context).pop(true)),
        DsButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.of(context).pop(false)),
      ],
      children: <Widget>[
        part(
          'What gets encrypted',
          Text(
            'Live positions, location history, places, arrivals and departures, the position in check-ins and SOS, and '
            'chat. Each phone encrypts them. The server only stores and passes on scrambled data and cannot read where '
            'anyone is.',
            style: words,
          ),
        ),
        part(
          'What the server still sees',
          Text('Who is in the circle, when phones are online and how often they upload.', style: words),
        ),
        part(
          'What changes',
          const DsBullets(<String>[
            'Trips, driving reports and weekly summaries are worked out by each phone for members who keep their data on '
                'it. This may use more battery and data and can arrive late.',
            'The admin map, Dawarich export and place alerts made by the server work only for members who allow server '
                'processing. Your phones work out arrivals and departures.',
            'SOS still reaches your circle, but the server and any SMS contact cannot be told the position.',
          ]),
        ),
        part(
          'Server processing is a later, separate choice',
          Text(
            'An admin can turn it on. Each member then decides for themselves whether the server may read their data. The '
            'server operator can read the data of members who allow it. Nobody can opt in another member.',
            style: words,
          ),
        ),
        const Padding(
          // The mockup leaves 16 dp before the buttons.
          padding: EdgeInsets.only(bottom: AppSpace.xs),
          child: DsNotice(
            tone: DsNoticeTone.warning,
            icon: OrbIcons.warningPlain,
            lineHeight: 19 / 13,
            title: 'Before you turn it on',
            message: 'You cannot go back to a normal circle.\n'
                'If every phone and the recovery phrase are lost, encrypted data cannot be recovered.\n'
                'Every member needs the latest app and an approved phone.\n'
                'Existing places are encrypted again and their server copies deleted. Location history already on the '
                'server stays until each person deletes it in their settings.',
          ),
        ),
      ],
    );
  }
}
