import 'package:flutter/material.dart';

import '../services/watch/watch_bridge.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/settings_parts.dart';

/// Settings > Watch: connection state of a paired Wear OS watch and the two
/// switches that matter, then in plain words what the watch sees and how it works.
class WatchSettingsScreen extends StatefulWidget {
  const WatchSettingsScreen({super.key, WatchBridge? bridge}) : _bridge = bridge;

  final WatchBridge? _bridge;

  @override
  State<WatchSettingsScreen> createState() => _WatchSettingsScreenState();
}

class _WatchSettingsScreenState extends State<WatchSettingsScreen> {
  WatchBridge get _b => widget._bridge ?? WatchBridge.instance;

  @override
  void initState() {
    super.initState();
    _b.refreshLink();
  }

  String _state(WatchLinkStatus s) {
    if (!_b.enabled) return 'Off';
    if (!s.available) {
      return WatchBridge.isApple ? 'Not available on this device' : 'Not available: this phone has no Google Play services';
    }
    if (s.nodes == 0) {
      return WatchBridge.isApple ? 'No Apple Watch with Orbitly found. Install it from the Watch app on the iPhone.' : 'No watch connected';
    }
    return s.names.isEmpty ? 'Connected' : 'Connected: ${s.names.join(', ')}';
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsScreen(
      title: 'Watch',
      backSize: 46,
      maxWidth: 640,
      children: <Widget>[
        ValueListenableBuilder<WatchLinkStatus>(
          valueListenable: _b.link,
          builder: (BuildContext context, WatchLinkStatus s, Widget? _) => DsRowGroup(
            children: <Widget>[
              DsListRow(
                leading: DsIconTile(OrbIcons.watch, size: 40, color: c.text),
                title: WatchBridge.isApple ? 'Apple Watch' : 'Wear OS watch',
                subtitle: _state(s),
                subtitleColor: _b.enabled && s.connected ? c.accentInk : null,
                minHeight: 68,
              ),
            ],
          ),
        ),
        DsRowGroup(
          children: <Widget>[
            DsToggleRow(
              title: 'Send to my watch',
              subtitle: 'Shows your people and lets the watch send SOS and I\'m OK.',
              minHeight: 70,
              value: _b.enabled,
              onChanged: (bool v) async {
                await _b.setEnabled(v);
                if (mounted) setState(() {});
              },
            ),
            DsToggleRow(
              title: 'Show Private circles',
              subtitle: 'When off, people from Private circles are left out on the watch.',
              minHeight: 70,
              value: _b.showPrivate,
              onChanged: _b.enabled
                  ? (bool v) async {
                      await _b.setShowPrivate(v);
                      if (mounted) setState(() {});
                    }
                  : null,
            ),
          ],
        ),
        const SettingsNotice(
          'For a Private circle this summary is readable on the watch. It travels only between your phone and your '
          'watch, never to the server. If you do not want that, switch "Show Private circles" off.',
          tone: DsNoticeTone.warning,
          icon: OrbIcons.lock,
        ),
        const DsSectionHeader('How the watch works'),
        const SettingsText(
          'Your phone keeps your sign-in and your Private circle keys. It sends your watch a short summary: names, '
          'last places, battery, alerts. Nothing else is stored on the watch, and the watch never goes to the '
          'internet by itself.',
        ),
        const SettingsText(
          'Buttons on the watch (SOS, I\'m OK, pause sharing) are carried out by this phone, so Orbitly must be '
          'running on it.',
        ),
        DsFootnote(
          WatchBridge.isApple
              ? 'Open the Watch app on your iPhone and install Orbitly (watchOS 9 or newer). '
                  'Steps: see "Orbitly on your watch" in the docs.'
              : 'Install Orbitly on your Wear OS watch (Galaxy Watch 4 or newer, Pixel Watch and others). '
                  'Older Samsung watches with Tizen are not supported. Steps: see "Orbitly on your watch" in the docs.',
        ),
      ],
    );
  }
}
