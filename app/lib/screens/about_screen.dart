import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../brand.dart';
import '../services/api_client.dart';
import '../services/app_compat.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/settings_parts.dart';

/// Settings > About: name, versions, the credit to the upstream project and the
/// AGPL-3.0 source offer. Kept in its own file so the credit does not depend on
/// any other screen.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  /// Registers the Orbitly / OpenFamily notice with Flutter's licence page.
  static void registerLicenses() {
    if (_registered) return;
    _registered = true;
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks(const <String>[Brand.name], '''
Orbitly is licensed under the GNU Affero General Public License v3.0.
It is a substantially extended fork of OpenFamily by wheresfrank and contributors
(${Brand.upstreamUrl}), also under the AGPL-3.0. Upstream copyright notices are kept.

Source code of this version: ${Brand.sourceUrlFor(AppCompat.version)}
Users who interact with a running Orbitly server over a network may obtain the
Corresponding Source of the version that server runs from ${Brand.sourceUrl}

Includes a modified copy of background_locator_2 (MIT; Copyright 2020 REKAB,
Copyright 2022 Yukams).''');
      yield LicenseEntryWithLineBreaks(
        const <String>['Inter'],
        await rootBundle.loadString('assets/fonts/Inter-OFL.txt', cache: false),
      );
    });
  }

  static bool _registered = false;

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  String _app = '';
  String _server = '';

  @override
  void initState() {
    super.initState();
    AboutScreen.registerLicenses();
    _load();
  }

  Future<void> _load() async {
    String app = '';
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      app = info.version;
    } catch (_) {}
    String server = '';
    try {
      final dynamic r = await ApiClient.get('/version');
      final dynamic v = r is Map ? r['version'] : null;
      if (v is String && v.isNotEmpty) server = v;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _app = app;
      _server = server;
    });
  }

  Future<void> _copy(String label, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('$label link copied')));
  }

  /// One project link with its own Copy button.
  Widget _link(String title, String url, String copyLabel, String copied) => DsListRow(
        title: title,
        subtitle: settingsHost(url),
        minHeight: 72,
        trailing: DsPillButton.small(
          label: 'Copy',
          semanticLabel: copyLabel,
          padding: 13,
          onPressed: () => _copy(copied, url),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final String source = Brand.sourceUrlFor(AppCompat.version);
    return DsScreen(
      title: 'About',
      backSize: 46,
      children: <Widget>[
        Column(
          children: <Widget>[
            ExcludeSemantics(child: Icon(OrbIcons.orbit, size: 80, color: c.accentInk)),
            const SizedBox(height: 6),
            Text(Brand.name, style: AppType.pageTitle.copyWith(height: 28 / 24, color: c.text)),
            const SizedBox(height: 8),
            Text(
              Brand.tagline,
              textAlign: TextAlign.center,
              style: AppType.text.copyWith(height: 20 / 14, color: c.muted),
            ),
          ],
        ),
        DsRowGroup(
          children: <Widget>[
            DsListRow(title: 'App version', value: _app.isEmpty ? 'Unknown' : _app, minHeight: 52),
            DsListRow(title: 'Server version', value: _server.isEmpty ? 'Not reported' : _server, minHeight: 52),
          ],
        ),
        const DsSectionHeader('Credits and license'),
        SelectableText(
          '${Brand.upstreamCredit}. ${Brand.name} is free software under the '
          '${Brand.licenseName}. Everyone who uses an ${Brand.name} server may '
          'get the source code of the version it runs.',
          style: AppType.text.copyWith(color: c.textSecondary),
        ),
        DsRowGroup(
          children: <Widget>[
            _link('Source code (${Brand.name})', source, 'Copy source code link', 'Source code'),
            _link(
              'Original project (${Brand.upstreamName})',
              Brand.upstreamUrl,
              'Copy ${Brand.upstreamName} project link',
              '${Brand.upstreamName} project',
            ),
            DsListRow(
              title: 'Open-source licenses',
              chevron: true,
              onTap: () => showLicensePage(
                context: context,
                applicationName: Brand.name,
                applicationVersion: _app.isEmpty ? null : _app,
                applicationLegalese: '${Brand.upstreamCredit}\n$source',
              ),
            ),
          ],
        ),
      ],
    );
  }
}
