import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/models/circle.dart';
import 'package:openfamily/models/member.dart';
import 'package:openfamily/theme/app_theme.dart';
import 'package:openfamily/widgets/location_tab_view.dart';

import '../support/location_fixtures.dart';

class _Calls {
  final List<String> log = <String>[];
}

Widget _app({
  List<Member> members = const <Member>[kSelf, kDriver, kAtHome],
  List<Circle> circles = kCircles,
  String circleName = 'Frank Family',
  String? selectedCircleId,
  bool circleSharingPaused = false,
  bool selectable = false,
  bool sharingPaused = false,
  bool loading = false,
  String? error,
  bool hasFamily = true,
  bool locationOff = false,
  PlacesLoader? places,
  _Calls? calls,
  ThemeData? theme,
  double textScale = 1,
  Future<void> Function()? quickInvite,
}) {
  final _Calls c = calls ?? _Calls();
  return MaterialApp(
    theme: theme ?? buildLightTheme(),
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: LocationTabView(
        map: const FakeMap(),
        circleName: circleName,
        selectedCircleId: selectedCircleId,
        circleSharingPaused: circleSharingPaused,
        onSelectCircle: selectable ? (String id) => c.log.add('select-circle:$id') : null,
        onResumeCircleSharing: () => c.log.add('resume'),
        circles: circles,
        members: members,
        selfId: 'me',
        sharingPaused: sharingPaused,
        loading: loading,
        error: error,
        hasFamily: hasFamily,
        locationOff: locationOff,
        placesLoader: places ?? fakePlaces,
        onCheckIn: () => c.log.add('checkin'),
        onSos: () => c.log.add('sos'),
        onOpenSettings: () => c.log.add('settings'),
        onInvite: () => c.log.add('invite'),
        onQuickInvite: quickInvite,
        onToggleSatellite: () => c.log.add('layers'),
        onLocate: () => c.log.add('locate'),
        onSelectMember: (Member m) => c.log.add('select:${m.id}'),
        onOpenCircle: (Circle x) => c.log.add('circle:${x.id}'),
        onManageCircles: () => c.log.add('manage'),
        onJoinCircle: () => c.log.add('join'),
        onRetry: () => c.log.add('retry'),
        onEnableLocation: () => c.log.add('enable'),
      ),
    ),
  );
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _expand(WidgetTester tester) async {
  await tester.fling(find.text('People'), const Offset(0, -500), 2000);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows floating controls, the circle pill and People rows', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(_app());
    await tester.pump();

    expect(find.text('Frank Family'), findsOneWidget);
    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(find.byTooltip('Switch to satellite'), findsOneWidget);
    expect(find.byTooltip('Center on my location'), findsOneWidget);
    expect(find.text('Check in'), findsOneWidget);
    expect(find.text('SOS'), findsOneWidget);

    expect(find.text('People'), findsOneWidget);
    expect(find.text('Places'), findsOneWidget);
    await _expand(tester);
    expect(find.text('Driving on 4th St'), findsOneWidget);
    expect(find.text('42 mph'), findsOneWidget);
    expect(find.text('At Home'), findsOneWidget);
    expect(find.text('18%'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Battery 18%, low')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('floating buttons call back', (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(calls: calls));
    await tester.pump();

    await tester.tap(find.text('Check in'));
    await tester.tap(find.text('SOS'));
    await tester.tap(find.byTooltip('Settings'));
    await tester.tap(find.byTooltip('Invite people'));
    await tester.tap(find.byTooltip('Switch to satellite'));
    await tester.tap(find.byTooltip('Center on my location'));
    expect(calls.log, <String>[
      'checkin',
      'sos',
      'settings',
      'invite',
      'layers',
      'locate',
    ]);
  });

  testWidgets('single circle: pill still shows the name and opens the list', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(
      _app(circles: const <Circle>[], circleName: 'Solo Circle'),
    );
    await tester.pump();
    expect(find.text('Solo Circle'), findsOneWidget);

    await tester.tap(find.text('Solo Circle'));
    await tester.pumpAndSettle();
    expect(find.text('Your circles'), findsOneWidget);
    expect(find.text('Create or join a circle'), findsOneWidget);
  });

  testWidgets('circle sheet lists circles; other circle opens its detail', (
    tester,
  ) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(calls: calls));
    await tester.pump();
    await tester.tap(find.text('Frank Family'));
    await tester.pumpAndSettle();

    expect(find.text('Soccer team'), findsOneWidget);
    // The row no longer spells "Shown on the map" out (run-on line); the
    // trailing check carries it, for sighted users and for TalkBack.
    expect(
      find.byWidgetPredicate(
        (Widget w) => w is Icon && w.semanticLabel == 'Shown on the map',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Shown on the map'), findsNothing);

    await tester.tap(find.text('Soccer team'));
    await tester.pumpAndSettle();
    expect(calls.log, contains('circle:c2'));
    expect(find.text('Your circles'), findsNothing);
  });

  testWidgets('circle sheet: create or join goes to manage', (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(calls: calls));
    await tester.pump();
    await tester.tap(find.text('Frank Family'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create or join a circle'));
    await tester.pumpAndSettle();
    expect(calls.log, contains('manage'));
  });

  testWidgets('tapping a person opens their full view with no extra tap', (
    tester,
  ) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(calls: calls));
    await tester.pump();

    await _expand(tester);
    expect(find.byKey(const Key('person_name')), findsNothing);
    await tester.tap(find.text('Driving on 4th St'));
    await tester.pump();
    expect(calls.log, contains('select:u1'));
    expect(find.text('Details and history'), findsNothing);
    expect(find.byKey(const Key('person_name')), findsOneWidget);
  });

  testWidgets('back button and system back both return from a person to everyone', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app());
    await tester.pump();
    for (final bool system in <bool>[false, true]) {
      await tester.tap(find.byKey(const ValueKey<String>('person-u1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('person_name')), findsOneWidget);
      if (system) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byTooltip('Back to everyone'));
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('person_name')), findsNothing);
      expect(find.text('People'), findsOneWidget);
    }
  });

  for (final (String state, String words, String fix, String call) in const <(String, String, String, String)>[
    ('paused sharing', 'Sharing paused.', 'Resume', 'resume'),
    ('location off', 'Location sharing is off', 'Enable', 'enable'),
  ]) {
    testWidgets('$state stays on screen, with its fix, while a person is open', (tester) async {
      _phone(tester);
      final calls = _Calls();
      await tester.pumpWidget(
          _app(calls: calls, circleSharingPaused: call == 'resume', locationOff: call == 'enable'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('person-u1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('person_name')), findsOneWidget);
      expect(find.textContaining(words), findsOneWidget);
      calls.log.clear();
      await tester.tap(find.text(fix));
      expect(calls.log, <String>[call]);
    });
  }

  testWidgets('SOS stays reachable however far the list is scrolled', (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(
      calls: calls,
      members: <Member>[
        for (int i = 0; i < 20; i++)
          Member(
            id: 'p$i',
            name: 'Person $i',
            position: kAtHome.position,
            status: MemberStatus.normal,
            batteryPercent: 50,
            address: '12 Oak Ave',
          ),
      ],
    ));
    await tester.pump();
    for (int i = 0; i < 3; i++) {
      await tester.fling(find.text('People'), const Offset(0, -600), 3000);
      await tester.pumpAndSettle();
    }
    expect(find.text('Person 0'), findsNothing);
    await tester.tap(find.text('SOS'));
    expect(calls.log, <String>['sos']);
  });

  testWidgets('own row says Location sharing paused when sharing is off', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(_app(sharingPaused: true));
    await tester.pump();
    expect(find.text('Location sharing paused'), findsOneWidget);
  });

  testWidgets('Places tab loads and lists saved places', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app());
    await tester.pump();
    await tester.tap(find.text('Places'));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('School'), findsOneWidget);
    expect(find.text('Manage places'), findsOneWidget);
    expect(find.text('Sam'), findsNothing);
  });

  testWidgets('Places tab empty and error states', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(places: () async => []));
    await tester.pump();
    await tester.tap(find.text('Places'));
    await tester.pumpAndSettle();
    expect(find.text('No places yet'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(places: () async => throw Exception('x')));
    await tester.pump();
    await tester.tap(find.text('Places'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load places'), findsOneWidget);
  });

  testWidgets('sheet state: loading', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(members: const [], loading: true));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('sheet state: error with retry is visible at the peek', (
    tester,
  ) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(
      _app(members: const [], error: 'Server down', calls: calls),
    );
    await tester.pump();
    expect(find.text('Server down'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(calls.log, contains('retry'));
  });

  testWidgets('sheet state: not in a circle offers Join', (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(
      _app(members: const [], hasFamily: false, calls: calls),
    );
    await tester.pump();
    await _expand(tester);
    await tester.tap(find.text('Join a circle'));
    expect(calls.log, contains('join'));
  });

  testWidgets('location-off banner offers Enable', (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(locationOff: true, calls: calls));
    await tester.pump();
    await tester.tap(find.text('Enable'));
    expect(calls.log, contains('enable'));
  });

  testWidgets('dragging the sheet up expands it and hides floating pills', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(_app());
    await tester.pump();
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      1,
    );
    await tester.fling(find.text('People'), const Offset(0, -600), 2000);
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      0,
    );
  });

  for (final double scale in <double>[1, 2]) {
    testWidgets('quick actions never cover the map centre (text x$scale)', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_app(textScale: scale));
      await tester.pump();
      final Size screen = tester.view.physicalSize;
      final Offset centre = Offset(screen.width / 2, screen.height / 2);
      final Rect actions = tester.getRect(
        find.byKey(const ValueKey<String>('map-quick-actions')),
      );
      final Rect side = tester.getRect(
        find.byKey(const ValueKey<String>('map-side-buttons')),
      );
      expect(actions.contains(centre), isFalse);
      expect(side.contains(centre), isFalse);
      // Docked in the lower part of the screen, within the width.
      expect(actions.top, greaterThan(screen.height / 2));
      // The side buttons sit between the top controls and the sheet, over neither.
      final Rect invite = tester.getRect(find.byTooltip('Invite people'));
      expect(side.top, greaterThan(invite.bottom));
      expect(side.bottom, lessThan(actions.top));
      expect(actions.left, greaterThanOrEqualTo(0));
      expect(side.right, lessThanOrEqualTo(screen.width));
      expect(actions.right, lessThanOrEqualTo(screen.width));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('dark theme at 2x text does not overflow', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      _app(theme: buildDarkTheme(), textScale: 2, locationOff: true),
    );
    await tester.pump();
    await _expand(tester);
  });

  testWidgets('selecting a circle in the pill sheet reports its id', (
    tester,
  ) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(
      _app(calls: calls, selectable: true, selectedCircleId: 'c1'),
    );
    await tester.pump();
    await tester.tap(find.text('Frank Family'));
    await tester.pumpAndSettle();
    expect(find.text('All circles'), findsOneWidget);
    await tester.tap(find.text('Soccer team'));
    await tester.pumpAndSettle();
    expect(calls.log, contains('select-circle:c2'));
    expect(calls.log, isNot(contains('circle:c2')));
    expect(find.text('Your circles'), findsNothing);
  });

  testWidgets('"All circles" selects the all scope', (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(calls: calls, selectable: true));
    await tester.pump();
    await tester.tap(find.text('Frank Family'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All circles'));
    await tester.pumpAndSettle();
    expect(calls.log, contains('select-circle:all'));
  });

  testWidgets('sharing paused in the selected circle shows a resume banner', (
    tester,
  ) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(
      _app(
        calls: calls,
        circleName: 'Soccer team',
        selectedCircleId: 'c2',
        circleSharingPaused: true,
        selectable: true,
      ),
    );
    await tester.pump();
    expect(find.textContaining('Sharing paused.'), findsOneWidget);
    await tester.tap(find.text('Resume'));
    expect(calls.log, contains('resume'));
  });

  testWidgets('no paused banner and no All row with a single circle', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(
      _app(circles: <Circle>[kCircles.first], selectable: true),
    );
    await tester.pump();
    expect(find.textContaining('Sharing paused.'), findsNothing);
    await tester.tap(find.text('Frank Family'));
    await tester.pumpAndSettle();
    expect(find.text('All circles'), findsNothing);
  });

  group('circle details are reachable from the pill', () {
    testWidgets('pill shows the family pulse, and paused as words', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_app(selectable: true, selectedCircleId: 'c1'));
      await tester.pump();
      // The old static "Location sharing: on" is now the family pulse (docs/user/family-pulse.md).
      expect(find.text('Location sharing: on'), findsNothing);
      // The pill shows the name; what it stands for is read out.
      expect(find.bySemanticsLabel(RegExp('Circle: .*Sam driving')), findsOneWidget);
      expect(find.byKey(const Key('circle-pill-alert')), findsNothing);

      await tester.pumpWidget(
        _app(
          selectable: true,
          circleName: 'Soccer team',
          selectedCircleId: 'c2',
          circleSharingPaused: true,
        ),
      );
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('Circle: Soccer team. Location sharing: paused')), findsOneWidget);
      expect(find.byKey(const Key('circle-pill-alert')), findsOneWidget);
      expect(find.textContaining('Sharing paused.'), findsOneWidget);
    });

    testWidgets('the sheet row opens details of the selected circle without '
        'changing selection', (tester) async {
      _phone(tester);
      final calls = _Calls();
      await tester.pumpWidget(
        _app(calls: calls, selectable: true, selectedCircleId: 'c1'),
      );
      await tester.pump();
      await tester.tap(find.text('Frank Family'));
      await tester.pumpAndSettle();
      // Named after the circle it opens (UI polish 2 review): it is not a second general action.
      expect(find.text('Details for Frank Family'), findsOneWidget);
      await tester.tap(find.text('Details for Frank Family'));
      await tester.pumpAndSettle();
      expect(calls.log, <String>['circle:c1']);
      expect(find.text('Your circles'), findsNothing);
    });

    testWidgets('each row has an info action; the row itself still selects', (
      tester,
    ) async {
      _phone(tester);
      final calls = _Calls();
      await tester.pumpWidget(
        _app(calls: calls, selectable: true, selectedCircleId: 'c1'),
      );
      await tester.pump();
      await tester.tap(find.text('Frank Family'));
      await tester.pumpAndSettle();
      final Finder info = find.byTooltip('More about Soccer team');
      expect(info, findsOneWidget);
      // 44 dp drawn, 48 dp to touch: a tap on the edge of that area still counts.
      await tester.tapAt(tester.getCenter(info) + const Offset(-23, 0));
      await tester.pumpAndSettle();
      expect(calls.log, <String>['circle:c2']);
    });

    testWidgets('header shows paused sharing for a paused circle', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(
          selectable: true,
          circleName: 'Soccer team',
          selectedCircleId: 'c2',
          circleSharingPaused: true,
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Soccer team'));
      await tester.pumpAndSettle();
      // The strip under the pill says it; the paused circle's row says it in its facts.
      expect(find.textContaining('Sharing paused. People in Soccer team'), findsOneWidget);
      expect(find.textContaining('Sharing paused'), findsWidgets);
    });

    testWidgets('"All circles" scope has no single-circle header', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_app(selectable: true, selectedCircleId: 'all'));
      await tester.pump();
      await tester.tap(find.text('Frank Family'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Details for '), findsNothing);
      expect(find.byTooltip('More about Soccer team'), findsOneWidget);
    });

    testWidgets('works at 200% text without overflow', (tester) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(selectable: true, selectedCircleId: 'c1', textScale: 2),
      );
      await tester.pump();
      await tester.tap(find.text('Frank Family'));
      await tester.pumpAndSettle();
      expect(find.text('Details for Frank Family'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('solo circle invite card', () {
    testWidgets('replaces "Add a person" and sends in one tap', (tester) async {
      _phone(tester);
      final _Calls c = _Calls();
      int sent = 0;
      await tester.pumpWidget(
        _app(
          members: const <Member>[kSelf],
          calls: c,
          quickInvite: () async => sent++,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Your family isn\u2019t on the map yet'), findsOneWidget);
      expect(find.text('Add a person'), findsNothing);
      await tester.tap(find.text('Send invite link'));
      await tester.pumpAndSettle();
      expect(sent, 1);
      expect(c.log, isNot(contains('invite')));
    });

    testWidgets('the secondary button opens the code screen', (tester) async {
      _phone(tester);
      final _Calls c = _Calls();
      await tester.pumpWidget(_app(members: const <Member>[kSelf], calls: c));
      await tester.pumpAndSettle();
      // The solo sheet opens at 60% so your own pin stays visible; the last button may need a scroll.
      await tester.ensureVisible(find.text('Show code or QR instead'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show code or QR instead'));
      await tester.pump();
      expect(c.log, contains('invite'));
    });

    testWidgets('is not shown once someone else is in the circle', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_app());
      await tester.pumpAndSettle();
      expect(find.text('Your family isn\u2019t on the map yet'), findsNothing);
    });

    testWidgets('fits at 200% text', (tester) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(members: const <Member>[kSelf], textScale: 2),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
