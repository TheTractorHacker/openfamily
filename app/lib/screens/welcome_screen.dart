import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'login_screen.dart';
import 'sign_up_screen.dart';

/// The onboarding entry point: what Orbitly does, then "Create account" and "Sign in".
///
/// Deliberately no map and no location request here: the OS permission
/// prompt belongs in the sequenced permissions step.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  static const List<(IconData, String, String)> _points = <(IconData, String, String)>[
    (
      OrbIcons.pin,
      'Know where your people are',
      'See the people you love on one calm map, and let them see you, only when you share.',
    ),
    (
      OrbIcons.bell,
      'Gentle heads-ups',
      'Get a note when someone arrives home or leaves school. Nothing noisy, never marketing.',
    ),
    (
      OrbIcons.shield,
      'Private by design',
      'Self-hosted. No ads. Your location stays in your circle, on your own server.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    void push(Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    return DsScreen(
      title: 'Orbitly',
      header: const SizedBox.shrink(),
      topGap: 36,
      actions: <Widget>[
        DsButton(label: 'Create account', onPressed: () => push(const SignUpScreen())),
        DsButton.secondary(label: 'Sign in', onPressed: () => push(const LoginScreen())),
      ],
      children: <Widget>[
        const Center(child: OrbitlyTile()),
        const DsGap(14),
        DsTitle('Orbitly', center: true, style: AppType.rootTitle.copyWith(height: AppType.normalLine)),
        const DsGap(32),
        DsCard(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          child: Column(
            children: <Widget>[
              for (int i = 0; i < _points.length; i++) ...<Widget>[
                if (i > 0) Divider(height: 1, color: c.divider),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
                  child: MergeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        DsIconTile(_points[i].$1, size: 40, color: c.accentInk),
                        const SizedBox(width: AppSpace.s14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(_points[i].$2, style: AppType.body.copyWith(height: AppType.normalLine, color: c.text)),
                              const SizedBox(height: AppSpace.xxs),
                              DsParagraph(_points[i].$3, small: true),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
