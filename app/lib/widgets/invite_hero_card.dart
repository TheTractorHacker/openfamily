import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'ds/ds.dart';

/// Shown in the People list when you are the only person in the circle, which
/// is the moment a family app is least useful. One tap sends an invite link
/// that installs the app and joins the circle; the code/QR screen stays one
/// tap away for people who would rather read a code out loud.
class InviteHeroCard extends StatefulWidget {
  const InviteHeroCard({
    super.key,
    required this.onSend,
    required this.onShowCode,
  });

  /// Creates an invite and opens the share sheet. The card shows a spinner
  /// until it completes.
  final Future<void> Function() onSend;

  /// Opens the invite code / QR screen.
  final VoidCallback onShowCode;

  @override
  State<InviteHeroCard> createState() => _InviteHeroCardState();
}

class _InviteHeroCardState extends State<InviteHeroCard> {
  bool _busy = false;

  Future<void> _send() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onSend();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.md),
      child: DsCard(
        tone: DsCardTone.nested,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Align(alignment: AlignmentDirectional.centerStart, child: _EmptySeats()),
            const SizedBox(height: AppSpace.md),
            Text('Your family isn’t on the map yet', style: AppType.heading.copyWith(color: c.text)),
            const SizedBox(height: AppSpace.xs),
            Text(
              'Send one link. It installs Orbitly and puts them in your '
              'circle, no codes to type.',
              style: AppType.secondary.copyWith(height: 1.5, color: c.muted),
            ),
            const SizedBox(height: AppSpace.lg),
            DsBusyButton(
              label: 'Send invite link',
              icon: OrbIcons.send,
              busy: _busy,
              height: 52,
              onPressed: _send,
            ),
            const SizedBox(height: AppSpace.xs),
            DsPillButton.text(
              label: 'Show code or QR instead',
              onPressed: _busy ? null : widget.onShowCode,
            ),
          ],
        ),
      ),
    );
  }
}

/// Three overlapping dashed circles with a plus: the seats waiting for family.
class _EmptySeats extends StatelessWidget {
  const _EmptySeats();

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    const double size = 44;
    const double step = 30;
    return ExcludeSemantics(
      child: SizedBox(
        height: size,
        width: size + step * 2,
        child: Stack(
          children: <Widget>[
            for (int i = 2; i >= 0; i--)
              PositionedDirectional(
                start: step * i,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: c.raised,
                    border: Border.all(
                      color: c.borderStrong,
                    ),
                  ),
                  child: Icon(
                    i == 0 ? OrbIcons.plus : OrbIcons.person,
                    color: c.accentInk,
                    size: 22,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
