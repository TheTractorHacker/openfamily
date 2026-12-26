import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/e2ee/e2ee_service.dart';
import '../services/e2ee/e2ee_trust.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';

const TextStyle kMono = TextStyle(
  fontFamily: 'monospace',
  fontSize: 20,
  fontWeight: FontWeight.w700,
  letterSpacing: 1.2,
  height: 1.5,
);

/// Digit groups for fingerprints and safety numbers: a dark well, four groups per line (two at
/// large text). [copyLabel] is the button under them; null leaves the button out, a long press
/// still copies the number.
class DigitBlock extends StatelessWidget {
  const DigitBlock({super.key, required this.digits, this.label, this.copyLabel = 'Copy'});
  final String digits;
  final String? label;
  final String? copyLabel;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: digits));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final List<String> g = digits.split(' ');
    // Groups that touch cannot be compared, so there are two per line when four would.
    final double scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final int perLine = scale > 1.3 || MediaQuery.sizeOf(context).width / scale < 330 ? 2 : 4;
    final TextStyle style =
        AppType.mono.copyWith(fontSize: 17, height: 26 / 17, fontWeight: FontWeight.w700, letterSpacing: 0, color: c.text);
    return DsWell(
      radius: AppRadius.button,
      padding: const EdgeInsets.all(AppSpace.s14 + 1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (label != null) ...<Widget>[
            ExcludeSemantics(child: CircleNote(label!, line: 18)),
            const SizedBox(height: AppSpace.sm),
          ],
          Semantics(
            container: true,
            label: '${label ?? 'Number'}: ${g.join(', ')}',
            excludeSemantics: true,
            onLongPressHint: 'copy',
            onLongPress: () => _copy(context),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: () => _copy(context),
              child: Column(
                children: <Widget>[
                  for (int i = 0; i < g.length; i += perLine) ...<Widget>[
                    if (i > 0) const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        for (int j = i; j < i + perLine; j++)
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(j < g.length ? g[j] : '', style: style),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (copyLabel != null) ...<Widget>[
            const SizedBox(height: AppSpace.s10),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: DsButton.small(padding: kCircleSmallPadding, label: copyLabel!, onPressed: () => _copy(context)),
            ),
          ],
        ],
      ),
    );
  }
}

/// MATCH / MISMATCH result of "Check my keys with the server".
///
/// It states plainly what the check does NOT prove: the server is the party
/// being checked, so agreement shows consistency, not authenticity.
class ServerRecordCard extends StatelessWidget {
  const ServerRecordCard({super.key, required this.check});
  final ServerRecordCheck check;

  @override
  Widget build(BuildContext context) {
    final bool ok = check.match;
    final DsColors c = DsColors.of(context);
    final String headline = ok
        ? 'MATCH'
        : (!check.registered ? 'NOT REGISTERED' : (check.revoked ? 'REVOKED' : 'MISMATCH'));
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Server record check: $headline',
      child: DsNotice(
        key: const Key('server-record-card'),
        tone: ok ? DsNoticeTone.success : DsNoticeTone.danger,
        strong: !ok,
        icon: ok ? OrbIcons.check : OrbIcons.warningPlain,
        lineHeight: 19 / 13,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: dsSpaced(<Widget>[
            Text(headline,
                key: const Key('server-record-verdict'), style: AppType.body.copyWith(fontSize: 14, height: 20 / 14)),
            if (ok)
              const Text('The server holds exactly the keys this phone generated.')
            else ...<Widget>[
              Text(check.problem ?? 'The server record does not match this phone.'),
              const Text(
                'What to do: do not trust this server for encrypted circles. '
                'Do not approve new members. Tell your family admin, compare the '
                'fingerprint below with "server e2ee-fingerprints" on the server, '
                'and re-register this phone\'s keys if the server record is wrong.',
              ),
            ],
            const Text(
              'This proves the server tells the same story as this phone '
              '(consistency). It does NOT prove authenticity: a dishonest server '
              'would pass this check. Authenticity comes from comparing safety '
              'numbers with each person, in person.',
            ),
            if (check.otherActive.isNotEmpty) ...<Widget>[
              Text('Other active keys on your account (${check.otherActive.length})',
                  style: AppType.label.copyWith(height: 19 / 13, color: c.text)),
              for (final k in check.otherActive) Text('${k.isRecovery ? 'Recovery phrase' : 'Device'}  ${k.short}'),
              const Text('If you do not recognise one of these, revoke it.'),
            ],
          ], 6),
        ),
      ),
    );
  }
}

/// A red or amber notice for a key-change / log alarm. [margin] is the space it brings itself
/// (0 in a list that already has gaps).
class AlarmBanner extends StatelessWidget {
  const AlarmBanner({super.key, required this.alarm, this.onDismiss, this.margin = AppSpace.md, this.icon, this.actions = const <Widget>[]});
  final E2eeAlarm alarm;
  final VoidCallback? onDismiss;
  final double margin;
  final IconData? icon;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: margin),
        child: DsNotice(
          tone: alarm.severe ? DsNoticeTone.danger : DsNoticeTone.warning,
          strong: alarm.severe,
          icon: icon ?? OrbIcons.warningPlain,
          lineHeight: 19 / 13,
          title: alarm.title,
          message: alarm.body,
          live: true,
          semanticPrefix: alarm.severe ? 'Warning' : 'Notice',
          onDismiss: onDismiss,
          actions: actions,
        ),
      );
}

/// "Verified" badge (local only; never sent anywhere).
class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({super.key, required this.level});
  final TrustLevel level;

  @override
  Widget build(BuildContext context) => switch (level) {
        TrustLevel.verified => const DsBadge('Verified', tone: DsBadgeTone.accent),
        TrustLevel.verifiedChanged => const DsBadge('KEY CHANGED', tone: DsBadgeTone.danger),
        TrustLevel.changed => const DsBadge('Key changed', tone: DsBadgeTone.warning),
        TrustLevel.seen => const DsBadge('Not verified'),
        TrustLevel.unseen => const DsBadge('No key yet'),
      };
}

String formatDate(DateTime d) {
  final DateTime l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)}';
}
