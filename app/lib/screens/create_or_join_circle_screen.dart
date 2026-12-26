import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import 'create_circle_screen.dart';
import 'join_circle_screen.dart';
import 'app_shell.dart';

/// Onboarding step: create a new family or join an existing one with an
/// invite code.
class CreateOrJoinCircleScreen extends StatelessWidget {
  const CreateOrJoinCircleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DsScreen(
      title: 'Your circle',
      showBack: false,
      step: 3,
      topGap: 36,
      children: <Widget>[
        const DsHeading(
          'Create or join a circle',
          padding: EdgeInsets.zero,
          subtitle:
              'A circle is the group of people you share your location with.',
        ),
        const DsGap(28),
        DsOptionCard(
          icon: OrbIcons.plusW20,
          title: 'Create a new circle',
          subtitle: 'Start a new circle to share locations.',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const CreateCircleScreen(),
            ),
          ),
        ),
        DsOptionCard(
          icon: OrbIcons.personAddW20,
          primary: false,
          title: 'Join a circle',
          subtitle: 'Enter an invite code from a circle member.',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => JoinCircleScreen(
                step: 4,
                onDone: () => Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute<void>(builder: (_) => const AppShell()),
                  (route) => false,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
