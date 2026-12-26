import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/ds/ds.dart';

import 'harness.dart';

/// Whole mockup pages built from nothing but the shared widgets. They prove the harness and
/// the widgets against the reference images (Permissions, Permissions2, Settings, Circle,
/// CircleSheet, Login) and serve as examples for screen authors.
void main() {
  void nothing() {}

  Widget permissions() => DsScreen(
        title: 'Permissions',
        step: 2,
        totalSteps: 6,
        topGap: 20,
        backSize: 46,
        actions: <Widget>[
          DsButton(label: 'Allow Location', onPressed: nothing),
          DsButton.secondary(label: 'Not now', onPressed: nothing),
        ],
        children: const <Widget>[
          DsPageDots(count: 4, index: 0),
          DsGap(24),
          Center(child: DsHeroIcon(OrbIcons.pin, size: 96, iconSize: 44, round: false)),
          DsGap(20),
          DsHeading(
            'Location access',
            center: true,
            padding: EdgeInsets.zero,
            subtitle: 'Orbitly collects and sends your precise location to your configured server to enable family '
                'location sharing, location history, and arrival and departure alerts, even when the app is closed or '
                'not in use. Your family members and server administrator can view shared locations.',
          ),
          DsNotice(message: 'Choose "Always Allow" to enable background location sharing.'),
        ],
      );

  shotTest('Permissions', (WidgetTester t) => shoot(t, 'SamplePermissions', permissions()));

  shotTest(
    'Permissions2',
    (WidgetTester t) => shoot(
      t,
      'Permissions2',
      permissions(),
      open: (BuildContext context) => showDsDialog<void>(
        context,
        builder: (_) => DsDialog(
          title: 'Skip Location access?',
          message: 'Without "Always Allow", background tracking won\'t work. Your family won\'t see your location when '
              'the app is closed.',
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
          actions: <Widget>[
            DsButton(label: 'Enable', onPressed: nothing),
            DsButton.secondary(label: 'Skip anyway', onPressed: nothing),
          ],
          children: <Widget>[
            Text('You can enable it later in Settings.',
                style: AppType.secondary.copyWith(height: 1.5, color: DsColors.of(context).muted)),
          ],
        ),
      ),
    ),
  );

  Widget settings() => DsScreen(
        title: 'Settings',
        gap: 10,
        topGap: 10,
        backSize: 46,
        children: <Widget>[
          const DsSearchField(hint: 'Search settings'),
          const DsNotice(
            icon: OrbIcons.info,
            iconGap: 12,
            lineHeight: 19 / 13,
            title: 'Update available (1.5.0)',
            message: 'Update Orbitly in the Play Store, or, if you installed it from your server, download it again at '
                'home.example.com/app.apk. Your current version keeps working.',
          ),
          const DsSectionHeader('Account'),
          DsRowGroup(children: <Widget>[
            DsListRow(title: 'Profile', subtitle: 'Your name and photo', chevron: true, onTap: nothing),
            Builder(
              builder: (BuildContext context) => Padding(
                padding: EdgeInsets.fromLTRB(DsRowScope.maybeOf(context)!.inset, 10, DsRowScope.maybeOf(context)!.inset, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const Text('Theme', style: AppType.body),
                    const SizedBox(height: 8),
                    DsSegmented<int>(
                      height: 44,
                      options: const <int, String>{0: 'System', 1: 'Light', 2: 'Dark'},
                      selected: 2,
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
            ),
            DsToggleRow(
              title: 'Keep me signed in',
              subtitle: 'On: this phone signs back in',
              info: 'More',
              minHeight: 69,
              value: true,
              onChanged: (_) {},
            ),
            DsListRow(title: 'Log out', destructive: true, minHeight: 52, onTap: nothing),
          ]),
          const DsSectionHeader('Circle'),
          DsRowGroup(children: <Widget>[
            DsListRow(title: 'Circles', subtitle: 'Who sees you', chevron: true, onTap: nothing),
            DsListRow(title: 'Family & friends', chevron: true, onTap: nothing),
            DsToggleRow(
              title: 'Location sharing',
              subtitle: 'On: your circles see you',
              info: 'More',
              value: true,
              onChanged: (_) {},
            ),
          ]),
          const DsSectionHeader('Notifications'),
          DsRowGroup(children: <Widget>[
            DsToggleRow(title: 'Push notifications', subtitle: 'On', info: 'More', value: false, onChanged: (_) {}),
          ]),
        ],
      );

  shotTest('Settings', (WidgetTester t) => shoot(t, 'SampleSettings', settings()));
  shotTest('Settings light', (WidgetTester t) => shoot(t, 'SampleSettings_light', settings(), dark: false));
  shotTest('Settings big text', (WidgetTester t) => shoot(t, 'SampleSettings_big', settings(), textScale: 2));

  Widget action(IconData icon, String label) => Expanded(
        child: DsCard(
          padding: const EdgeInsets.symmetric(horizontal: 13),
          onTap: nothing,
          child: SizedBox(
            height: 62,
            child: Builder(
              builder: (BuildContext context) => Row(children: <Widget>[
                Icon(icon, size: 22, color: DsColors.of(context).accentInk),
                const SizedBox(width: 10),
                Text(label, style: AppType.text.copyWith(fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      );

  Widget circle() => DsScreen(
        title: 'Circle',
        root: true,
        header: const Text('Circle', style: AppType.rootTitle),
        bottomBar: DsTabBar(
          selectedIndex: 3,
          onSelected: (_) {},
          tabs: const <DsTab>[
            DsTab(icon: OrbIcons.pin, label: 'Map'),
            DsTab(icon: OrbIcons.car, label: 'Driving'),
            DsTab(icon: OrbIcons.shield, label: 'Safety'),
            DsTab(icon: OrbIcons.people, label: 'Circle'),
          ],
        ),
        children: <Widget>[
          DsCard(
            radius: AppRadius.card,
            child: Builder(
              builder: (BuildContext context) => Column(children: <Widget>[
                Row(children: <Widget>[
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                      Text('Family', style: AppType.heading.copyWith(height: AppType.normalLine)),
                      Text('3 people · you manage this circle',
                          style: AppType.helper.copyWith(height: AppType.normalLine, color: DsColors.of(context).muted)),
                    ]),
                  ),
                  DsButton.small(label: 'Switch', height: 36, onPressed: nothing),
                ]),
                const SizedBox(height: 14),
                Row(children: <Widget>[
                  const DsAvatar(name: 'Alex', you: true, size: 40, fontSize: 16),
                  const SizedBox(width: 8),
                  const DsAvatar(name: 'Sam', color: Color(0xFF7DD3FC), size: 40, fontSize: 16),
                  const SizedBox(width: 8),
                  const DsAvatar(name: 'Jo', color: Color(0xFFF9A8D4), size: 40, fontSize: 16),
                  const Spacer(),
                  DsButton(label: 'Invite', height: 40, radius: AppRadius.pill, padding: 16, onPressed: nothing),
                ]),
              ]),
            ),
          ),
          Row(children: <Widget>[
            action(OrbIcons.chat, 'Chat'),
            const SizedBox(width: 10),
            action(OrbIcons.pin, 'Places'),
          ]),
          const DsGap(20),
          const DsSectionHeader('You', padding: EdgeInsets.zero),
          DsRowGroup(metrics: DsRowMetrics.plain, children: <Widget>[
            DsListRow(title: 'Profile', plainTitle: true, value: 'Alex', onTap: nothing),
            Builder(
              builder: (BuildContext context) => DsListRow(
                title: 'Location sharing',
                plainTitle: true,
                value: 'On',
                valueColor: DsColors.of(context).accentInk,
                onTap: nothing,
              ),
            ),
            DsListRow(title: 'Notifications', plainTitle: true, value: 'On', onTap: nothing),
            DsListRow(title: 'Security', plainTitle: true, value: 'Password, devices', onTap: nothing),
            DsListRow(title: 'All settings', plainTitle: true, chevron: true, onTap: nothing),
          ]),
          DsButton(
            label: 'Log out on this phone',
            style: DsPillStyle.dangerOutline,
            height: 48,
            fontSize: 14,
            onPressed: nothing,
          ),
        ],
      );
  shotTest('Circle', (WidgetTester t) => shoot(t, 'SampleCircle', circle(), pushed: false));

  shotTest(
    'CircleSheet',
    (WidgetTester t) => shoot(
      t,
      'CircleSheet',
      const Scaffold(),
      open: (BuildContext context) => showDsSheet<void>(
        context,
        builder: (_) => DsSheet(
          title: 'Temporary circle',
          children: <Widget>[
            Builder(
              builder: (BuildContext context) =>
                  Text('Road trip ends in 2 days.', style: AppType.secondary.copyWith(height: 19 / 13, color: DsColors.of(context).muted)),
            ),
            DsRowGroup(nested: true, metrics: DsRowMetrics.roomy, children: <Widget>[
              DsListRow(leading: const DsIconTile(OrbIcons.clock), title: 'Extend by 1 day', onTap: nothing),
              DsListRow(leading: const DsIconTile(OrbIcons.clock), title: 'Extend by 3 days', onTap: nothing),
              DsListRow(leading: const DsIconTile(OrbIcons.clock), title: 'Extend by 1 week', onTap: nothing),
            ]),
            DsRowGroup(danger: true, metrics: DsRowMetrics.roomy, children: <Widget>[
              DsListRow(
                leading: const DsIconTile(OrbIcons.stopCircle, tone: DsTileTone.danger),
                title: 'End now',
                subtitle: 'Everyone stops seeing each other in this circle right away. This cannot be undone.',
                destructive: true,
                onTap: nothing,
              ),
            ]),
          ],
        ),
      ),
    ),
  );

  shotTest(
    'widgets',
    (WidgetTester t) => shoot(
      t,
      'widgets',
      DsScreen(
        title: 'Everything else',
        trailing: <Widget>[DsIconButton(icon: OrbIcons.more, tooltip: 'More', badge: true, onPressed: nothing)],
        children: <Widget>[
          const DsTextField(label: 'Email', hint: 'you@example.com', helper: 'We never show it.'),
          const DsTextField(label: 'Password', initialValue: 'examplepass', obscure: true),
          const DsTextField(label: 'Name', initialValue: 'Sam', errorText: 'Taken'),
          DsSelectField(label: 'Type', value: 'Custom', onTap: nothing),
          DsChipRow(children: <Widget>[
            DsChoiceChip(label: '1 hour', selected: true, onTap: nothing),
            DsChoiceChip(label: '1 day', selected: false, onTap: nothing),
            DsChoiceChip(label: '5', selected: true, squared: true, onTap: nothing),
            DsSelectButton(value: 'Everyone', onTap: nothing),
          ]),
          DsChipRow(children: <Widget>[
            for (final DsBadgeTone tone in DsBadgeTone.values) DsBadge(tone.name, tone: tone),
            const DsStatusChip(label: 'Driving', icon: OrbIcons.car, color: AppColors.sky),
          ]),
          for (final DsNoticeTone tone in DsNoticeTone.values)
            DsNotice(tone: tone, title: tone.name, message: 'Short words about it.', onDismiss: nothing),
          DsNotice(
            tone: DsNoticeTone.warning,
            message: 'Check this first.',
            actionsInRow: true,
            actions: <Widget>[
              DsButton.secondary(label: 'Later', height: 44, onPressed: nothing),
              DsButton(label: 'Fix', style: DsPillStyle.amber, height: 44, onPressed: nothing),
            ],
          ),
          DsStrip(message: 'Location is off', actionLabel: 'Fix', onAction: nothing),
          DsChoiceCard(title: 'Permanent', subtitle: 'Stays until you delete it.', selected: true, onTap: nothing),
          DsChoiceCard(title: 'Temporary', subtitle: 'Ends on a day you pick.', selected: false, onTap: nothing),
          DsCheckRow(label: 'I understand', value: true, onChanged: (_) {}),
          DsCheckRow(label: 'I understand', value: false, onChanged: (_) {}),
          DsSliderField(label: 'Alert area', valueLabel: '500 ft', value: 0.4, onChanged: (_) {}),
          DsOptionCard(icon: OrbIcons.plus, title: 'Create a new circle', subtitle: 'Start one.', onTap: nothing),
          for (final DsPillStyle style in DsPillStyle.values)
            DsButton(label: style.name, style: style, icon: OrbIcons.check, onPressed: nothing),
          const DsButton(label: 'Disabled', onPressed: null),
          const DsStatStrip(stats: <DsStat>[
            DsStat(value: '9.1 mi', label: 'Distance'),
            DsStat(value: '22 min', label: 'Duration'),
            DsStat(value: '52 mph', label: 'Top speed'),
          ]),
          const DsFact(label: 'New key', value: '7F3A 91C2 D04E 5B68', mono: true),
          const DsBullets(<String>['Members see a notice.', 'Every change is signed.']),
          const DsFootnote('These checks run on this phone.'),
        ],
      ),
      height: 2700,
    ),
  );
}
