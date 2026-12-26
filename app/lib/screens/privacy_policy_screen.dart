import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/settings_parts.dart';

/// Available offline and before sign-in so users can review data handling
/// before connecting to a server or granting location permission.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  static const sections = <(String, String)>[
    (
      'Your server and its operator',
      'Orbitly is a self-hosted location sharing app for your circles. Your chosen server '
          'operator controls the account and location data stored on that server. '
          'Ask the operator about their contact details, backups, retention and '
          'any additional privacy terms before joining. Orbitly does not '
          'provide a hosted location service. The app requires an HTTPS server '
          'address and will not connect to servers over unencrypted HTTP.'
    ),
    (
      'Information collected',
      'The app sends your email, display name, optional phone number and '
          'profile photo, family membership, device information and push endpoint '
          'to your configured server. When location sharing is enabled, it '
          'collects and sends precise location, timestamps, accuracy, battery '
          'level and movement information, including when the app is closed or '
          'not in use. Saved places, alert notes and optional emergency contacts '
          'are also stored on the server.'
    ),
    (
      'How location is used and shared',
      'Location supports the family map, location history, arrival and '
          'departure alerts, check-ins and help/SOS alerts. Family members and '
          'the server administrator can view shared locations. If the operator '
          'enables SMS, emergency contacts can receive SOS share links. SOS does '
          'not contact emergency services.'
    ),
    (
      'Other service providers',
      'By default, OpenStreetMap street tiles and Esri satellite tiles '
          'receive map requests, including the area you view and your IP '
          'address. Your operator can configure other providers or self-host '
          'tiles; custom map tile URLs must use HTTPS. Android notifications are delivered by your own server over a '
          'direct connection and, optionally, ntfy or another UnifiedPush '
          'distributor. Optional Twilio SMS processes destination phone numbers '
          'and alert share links. On iOS, push notifications use Apple APNs.'
    ),
    (
      'Retention and deletion',
      'The standard server retains detailed location history for 90 days. '
          'The last known location remains until account deletion. Alert share '
          'links expire after 24 hours. You can delete your account in Settings '
          '→ Delete account. If you are the last administrator of a family with '
          'other members, first promote another administrator. Contact your '
          'server operator to request deletion without the app, resolve access '
          'issues, or ask about backups and retained audit records. Shared '
          'family places and records belonging to other members may remain.'
    ),
    (
      'Your controls and security',
      'Turn off Location sharing in Settings to stop this device reporting '
          'its location. You can also revoke Android location permissions, '
          'manage notifications, change your profile or log out. Orbitly '
          'only connects to HTTPS servers, encrypting network traffic in transit. In a Normal circle, '
          'locations and chat are readable by the server. In a Private circle they are end-to-end '
          'encrypted between members\' phones, except the location data of members who let the server '
          'process it, which the server can read. A sealed copy of this phone\'s own encryption key is kept on the '
          'phone where it survives reinstalling the app (Android: Google Play services Block Store, also stored '
          'end-to-end encrypted in your Google account when your phone has a screen lock; iPhone: the keychain, '
          'not synced to iCloud Keychain); turn it off in Settings, Security. Optional biometric '
          'unlock protects access to the app interface. Orbitly contains no '
          'advertising, analytics or crash-reporting SDK.'
    ),
    (
      'Contact and policy updates',
      'For access, correction or deletion of server data, contact the '
          'administrator who provided your server address or invitation. '
          'The Orbitly software publisher can be reached at '
          'info@foleyit.com for app support, but cannot directly access '
          'or erase data on a self-hosted server. Public privacy policy and '
          'account deletion instructions: https://foleyit.com/privacy.html '
          'and https://foleyit.com/delete-account.html. Do not post private '
          'locations, passwords or account details in public project discussions.'
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsScreen(
      title: 'Privacy policy',
      backSize: 46,
      maxWidth: 640,
      gap: AppSpace.lg,
      topGap: AppSpace.lg,
      children: <Widget>[
        const DsFootnote('Orbitly privacy policy · Updated October 17, 2026'),
        for (final (String title, String text) in sections)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Semantics(header: true, child: Text(title, style: AppType.body.copyWith(color: c.text))),
              const SizedBox(height: 6),
              // Not SelectableText: it keeps 3 px free for a cursor, and lines break too early.
              SelectionArea(
                child: ExactLines(
                  lineHeight: MediaQuery.textScalerOf(context).scale(13) * 1.55,
                  child: Text(text, style: AppType.secondary.copyWith(height: 1.55, color: c.textSecondary)),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
