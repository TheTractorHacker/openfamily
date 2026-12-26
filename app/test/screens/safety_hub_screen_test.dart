import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/screens/safety_hub_screen.dart';
import 'package:openfamily/services/inbox_service.dart';

void main() {
  setUp(InboxStore.instance.reset);

  Widget hub(Future<dynamic> Function() crashes, {bool shown = true, bool sms = true}) => MaterialApp(
        home: TickerMode(
          enabled: shown,
          child: Scaffold(body: SafetyHubScreen(smsConfigured: sms, loadCrashes: crashes)),
        ),
      );

  testWidgets('never claims there were no crashes before the server said so', (WidgetTester tester) async {
    await tester.pumpWidget(hub(() async => throw Exception('offline')));
    await tester.pump();
    expect(find.text('None so far'), findsNothing);
    expect(find.text('Possible crashes in your circle'), findsOneWidget);
  });

  testWidgets('asks again when the tab comes back into view', (WidgetTester tester) async {
    List<Object> crashes = <Object>[];
    Future<dynamic> load() async => <String, dynamic>{'crashes': crashes};
    await tester.pumpWidget(hub(load));
    await tester.pump();
    expect(find.text('None so far'), findsOneWidget);
    crashes = <Object>[
      <String, dynamic>{'id': '1', 'status': 'possible'},
    ];
    await tester.pumpWidget(hub(load, shown: false));
    await tester.pumpWidget(hub(load));
    await tester.pump();
    expect(find.text('1 possible crash'), findsOneWidget);
    expect(find.text('None so far'), findsNothing);
  });

  testWidgets('only says contacts are texted when the server can text', (WidgetTester tester) async {
    await tester.pumpWidget(hub(() async => <String, dynamic>{'crashes': <Object>[]}, sms: false));
    await tester.pump();
    expect(find.text('Texted when you send an SOS'), findsNothing);
    expect(find.text('Text alerts are not set up'), findsOneWidget);
  });
}
