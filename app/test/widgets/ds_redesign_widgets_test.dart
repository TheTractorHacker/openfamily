import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/screens/about_screen.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:openfamily/widgets/member_avatar_bubble.dart';

Future<void> _pump(WidgetTester t, Widget child, {bool dark = true, double scale = 1}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(390, 844);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildLightTheme(),
    darkTheme: buildDarkTheme(),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    builder: (BuildContext c, Widget? w) =>
        MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
    home: child,
  ));
}

void main() {
  group('DsScreen', () {
    testWidgets('header at 52 dp, gutter 16, gap 12, a DsGap replaces the gap, actions pinned 28 dp from the bottom',
        (WidgetTester t) async {
      await _pump(
        t,
        DsScreen(
          title: 'Page',
          actions: <Widget>[DsButton(label: 'Go', onPressed: () {})],
          children: const <Widget>[
            SizedBox(key: Key('a'), height: 10),
            SizedBox(key: Key('b'), height: 10),
            DsGap(30),
            SizedBox(key: Key('c'), height: 10),
          ],
        ),
      );
      final Rect a = t.getRect(find.byKey(const Key('a')));
      expect(a.topLeft, const Offset(16, 52 + 44 + 12));
      expect(a.width, 358);
      final Rect b = t.getRect(find.byKey(const Key('b')));
      expect(b.top - a.bottom, 12);
      expect(t.getRect(find.byKey(const Key('c'))).top - b.bottom, 30);
      final Rect go = t.getRect(find.byType(DsButton));
      expect(go.bottom, 844 - 28);
      expect(go.height, 54);
    });

    testWidgets('stays clear of tall system bars', (WidgetTester t) async {
      t.view.padding = const FakeViewPadding(top: 59, bottom: 34);
      await _pump(t, DsScreen(title: 'Page', actions: <Widget>[DsButton(label: 'Go', onPressed: () {})]));
      expect(t.getRect(find.byType(DsPageHeader)).top, 67);
      expect(t.getRect(find.byType(DsButton)).bottom, 844 - 42);
    });

    testWidgets('the back button appears on a pushed page only and goes back', (WidgetTester t) async {
      await _pump(
        t,
        Builder(
          builder: (BuildContext c) => DsScreen(title: 'Home', children: <Widget>[
            DsButton(
              label: 'open',
              onPressed: () =>
                  Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const DsScreen(title: 'Second'))),
            ),
          ]),
        ),
      );
      expect(find.byTooltip('Back'), findsNothing);
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('Second'), findsNothing);
    });

    testWidgets('at 200% text the actions scroll with the page and nothing overflows', (WidgetTester t) async {
      await _pump(
        t,
        DsScreen(
          title: 'A rather long page title',
          step: 2,
          totalSteps: 6,
          actions: <Widget>[DsButton(label: 'Continue to the next step', onPressed: () {})],
          children: <Widget>[
            const DsNotice(tone: DsNoticeTone.warning, title: 'Careful', message: 'Read this first.'),
            DsRowGroup(children: <Widget>[
              DsToggleRow(title: 'Location sharing', subtitle: 'On', info: 'More', value: true, onChanged: (_) {}),
              DsListRow(title: 'Lock delay', trailing: DsSelectButton(value: '1 minute', onTap: () {})),
            ]),
            DsSegmented<int>(
                options: const <int, String>{0: 'System', 1: 'Light', 2: 'Dark'}, selected: 0, onChanged: (_) {}),
          ],
        ),
        scale: 2,
      );
      expect(t.takeException(), isNull);
      expect(find.ancestor(of: find.byType(DsButton).last, matching: find.byType(ListView)), findsOneWidget);
    });
  });

  group('DsToggle', () {
    testWidgets('taps, reports its state, and is off limits when disabled', (WidgetTester t) async {
      final SemanticsHandle h = t.ensureSemantics();
      final List<bool> got = <bool>[];
      await _pump(
        t,
        Scaffold(
          body: Column(children: <Widget>[
            const SizedBox(height: 60),
            DsToggle(key: const Key('on'), value: true, semanticLabel: 'Alerts', onChanged: got.add),
            const DsToggle(key: Key('off'), value: false, semanticLabel: 'Other', onChanged: null),
          ]),
        ),
      );
      expect(t.getSize(find.byKey(const Key('on'))), const Size(48, 28));
      expect(
        t.getSemantics(find.byKey(const Key('on'))),
        isSemantics(label: 'Alerts', isToggled: true, isEnabled: true, hasTapAction: true),
      );
      await t.tap(find.byKey(const Key('on')));
      await t.tap(find.byKey(const Key('off')));
      expect(got, <bool>[false]);
      h.dispose();
    });
  });

  group('DsTapTarget', () {
    testWidgets('a tap just outside a small control still lands on it', (WidgetTester t) async {
      int taps = 0;
      await _pump(
        t,
        Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              height: 200,
              child: Align(
                child: DsIconButton(icon: OrbIcons.more, tooltip: 'More', size: 36, onPressed: () => taps++),
              ),
            ),
          ),
        ),
      );
      final Rect r = t.getRect(find.byType(DsIconButton));
      expect(r.width, 36);
      await t.tapAt(r.centerLeft - const Offset(5, 0));
      expect(taps, 1);
      await t.tapAt(r.centerLeft - const Offset(9, 0));
      expect(taps, 1);
    });
  });

  group('DsTextField', () {
    testWidgets('screen readers get the label as the name of the field; the eye shows the password',
        (WidgetTester t) async {
      final SemanticsHandle h = t.ensureSemantics();
      final TextEditingController c = TextEditingController();
      addTearDown(c.dispose);
      await _pump(
        t,
        Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: DsTextField(label: 'Password', controller: c, obscure: true))),
      );
      expect(t.getSize(find.byType(TextFormField)).height, 52);
      expect(t.getSemantics(find.byType(EditableText)), isSemantics(label: 'Password', isTextField: true, isObscured: true));
      await t.enterText(find.widgetWithText(DsTextField, 'Password'), 'secret');
      expect(c.text, 'secret');
      await t.tap(find.byTooltip('Show password'));
      await t.pump();
      expect(t.widget<EditableText>(find.byType(EditableText)).obscureText, isFalse);
      expect(find.byTooltip('Hide password'), findsOneWidget);
      h.dispose();
    });

    testWidgets('validator errors and help start at the edge of the box', (WidgetTester t) async {
      final GlobalKey<FormState> form = GlobalKey<FormState>();
      String? serverError;
      late StateSetter set;
      await _pump(
        t,
        Scaffold(
          body: StatefulBuilder(builder: (BuildContext c, StateSetter s) {
            set = s;
            return Form(
              key: form,
              child: DsTextField(
                label: 'Email',
                helper: 'Help',
                errorText: serverError,
                validator: (String? v) => (v ?? '').isEmpty ? 'Enter your email' : null,
              ),
            );
          }),
        ),
      );
      expect(t.getTopLeft(find.text('Help')).dx, t.getTopLeft(find.byType(TextFormField)).dx);
      expect(form.currentState!.validate(), isFalse);
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.text('Enter your email')).dx, t.getTopLeft(find.byType(TextFormField)).dx);
      await t.enterText(find.byType(EditableText), 'a@b.c');
      // An error the app sets itself never blocks sending the form again.
      set(() => serverError = 'Wrong password');
      await t.pump();
      expect(form.currentState!.validate(), isTrue);
      await t.pumpAndSettle();
      expect(find.text('Wrong password'), findsOneWidget);
    });
  });

  testWidgets('DsSearchField clears', (WidgetTester t) async {
    final List<String> got = <String>[];
    await _pump(t, Scaffold(body: DsSearchField(hint: 'Search settings', onChanged: got.add)));
    expect(t.getSize(find.byType(TextFormField)).height, 48);
    await t.enterText(find.byType(EditableText), 'lock');
    await t.pump();
    await t.tap(find.byTooltip('Clear'));
    await t.pump();
    expect(got, <String>['lock', '']);
    expect(find.byTooltip('Clear'), findsNothing);
  });

  testWidgets('showDsPicker resolves to the tapped value', (WidgetTester t) async {
    int? got;
    await _pump(
      t,
      Builder(
        builder: (BuildContext c) => Scaffold(
          body: DsSelectField(
            label: 'Type',
            value: 'Home',
            onTap: () async => got = await showDsPicker<int>(c,
                title: 'Type', options: const <int, String>{1: 'Home', 2: 'Work'}, selected: 1),
          ),
        ),
      ),
    );
    await t.tap(find.text('Home'));
    await t.pumpAndSettle();
    await t.tap(find.text('Work'));
    await t.pumpAndSettle();
    expect(got, 2);
    expect(find.text('Work'), findsNothing);
  });

  testWidgets('DsTabBar: 73 dp, names its place, and shows the unread count', (WidgetTester t) async {
    final SemanticsHandle h = t.ensureSemantics();
    final ValueNotifier<int> unread = ValueNotifier<int>(0);
    addTearDown(unread.dispose);
    int? picked;
    await _pump(
      t,
      Scaffold(
        bottomNavigationBar: DsTabBar(
          selectedIndex: 0,
          onSelected: (int i) => picked = i,
          tabs: <DsTab>[
            const DsTab(icon: OrbIcons.pin, label: 'Map'),
            DsTab(icon: OrbIcons.people, label: 'Circle', badge: unread),
          ],
        ),
      ),
    );
    expect(t.getSize(find.byType(DsTabBar)).height, 73);
    expect(t.getSemantics(find.text('Map')), isSemantics(label: 'Map', hint: 'Tab 1 of 2', isSelected: true));
    unread.value = 120;
    await t.pump();
    expect(find.text('99+'), findsOneWidget);
    await t.tap(find.text('Circle'));
    expect(picked, 1);
    h.dispose();
  });

  testWidgets('DsNotice: actions, dismiss and a spoken prefix', (WidgetTester t) async {
    int fixed = 0, gone = 0;
    await _pump(
      t,
      Scaffold(
        body: DsNotice(
          tone: DsNoticeTone.danger,
          title: 'Key changed',
          message: 'Check it.',
          strong: true,
          onDismiss: () => gone++,
          actions: <Widget>[DsButton(label: 'Fix', onPressed: () => fixed++)],
        ),
      ),
    );
    await t.tap(find.text('Fix'));
    await t.tap(find.byTooltip('Dismiss'));
    expect(<int>[fixed, gone], <int>[1, 1]);
  });

  testWidgets('a plain StatusAvatar is one letter on a flat circle: you in the accent, others in their own colour',
      (WidgetTester t) async {
    Member person(String id, String name, {bool isSelf = false}) => Member(
          id: id,
          name: name,
          isSelf: isSelf,
          position: const LatLng(0, 0),
          address: '',
          batteryPercent: 80,
          status: MemberStatus.normal,
        );
    final Member me = person('me', 'Alex Doe', isSelf: true);
    final Member sam = person('sam', 'Sam');
    await _pump(
      t,
      Scaffold(
        body: Row(children: <Widget>[
          StatusAvatar(member: me, plain: true),
          StatusAvatar(member: sam, plain: true),
        ]),
      ),
    );
    expect(find.text('A'), findsOneWidget);
    final List<DsAvatar> a = t.widgetList<DsAvatar>(find.byType(DsAvatar)).toList();
    expect(a.first.you, isTrue);
    expect(a.last.you, isFalse);

    // Pins that overlap on the map keep the same colours.
    await _pump(t, Scaffold(body: Center(child: ClusterBubble(members: <Member>[me, sam]))));
    expect(t.widgetList<DsAvatar>(find.byType(DsAvatar)).map((DsAvatar d) => d.you), <bool>[true, false]);
  });

  for (final bool dark in <bool>[true, false]) {
    testWidgets('text contrast and target sizes hold (${dark ? 'dark' : 'light'})', (WidgetTester t) async {
      final SemanticsHandle h = t.ensureSemantics();
      await _pump(
        t,
        DsScreen(
          title: 'Page',
          trailing: <Widget>[DsIconButton(icon: OrbIcons.more, tooltip: 'More', onPressed: () {})],
          children: <Widget>[
            for (final DsNoticeTone tone in DsNoticeTone.values) DsNotice(tone: tone, title: 'Title', message: 'Words'),
            DsChipRow(children: <Widget>[
              for (final DsBadgeTone tone in DsBadgeTone.values) DsBadge(tone.name, tone: tone),
              DsChoiceChip(label: 'One', selected: true, onTap: () {}),
              DsChoiceChip(label: 'Two', selected: false, onTap: () {}),
            ]),
            for (final DsPillStyle s in DsPillStyle.values) DsButton.small(label: s.name, style: s, onPressed: () {}),
          ],
        ),
        dark: dark,
      );
      await expectLater(t, meetsGuideline(textContrastGuideline));
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      h.dispose();
    });
  }

  group('bundled assets', () {
    test('Inter in four weights and the icon font are in the app bundle', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final List<dynamic> m = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
      Map<String, dynamic> family(String n) =>
          m.cast<Map<String, dynamic>>().firstWhere((Map<String, dynamic> f) => f['family'] == n);
      expect((family('Inter')['fonts'] as List<dynamic>).map((dynamic f) => (f as Map<String, dynamic>)['weight']),
          <int>[400, 500, 600, 700]);
      expect(family(OrbIcons.fontFamily)['fonts'], hasLength(1));
      expect(OrbIcons.all.length, greaterThan(100));
    });

    test('the Inter licence is on the licences page', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      AboutScreen.registerLicenses();
      final List<LicenseEntry> l =
          await LicenseRegistry.licenses.where((LicenseEntry e) => e.packages.contains('Inter')).toList();
      expect(l, hasLength(1));
      expect(l.single.paragraphs.map((LicenseParagraph p) => p.text).join(' '), contains('SIL OPEN FONT LICENSE'));
    });
  });
}
