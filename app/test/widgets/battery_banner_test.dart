import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/widgets/battery_banner.dart';

Widget host(Widget w) => MaterialApp(home: Scaffold(body: w));

void main() {
  test('visible only when the phone says it is not exempt', () {
    expect(batteryBannerVisible(null), isFalse);
    expect(batteryBannerVisible(const BatteryBannerState(exempt: null, manufacturer: '')), isFalse);
    expect(batteryBannerVisible(const BatteryBannerState(exempt: true, manufacturer: '')), isFalse);
    expect(batteryBannerVisible(const BatteryBannerState(exempt: false, manufacturer: '')), isTrue);
  });

  test('Samsung text names the exact setting', () {
    expect(batteryBannerText('samsung'), contains('Unrestricted'));
    expect(batteryBannerText('Google'), isNot(contains('Samsung')));
  });

  testWidgets('shows until exempt, then disappears after the fix', (WidgetTester t) async {
    bool exempt = false;
    int fixes = 0;
    await t.pumpWidget(host(BatteryBanner(
      read: () async => BatteryBannerState(exempt: exempt, manufacturer: 'samsung'),
      onFix: () async {
        fixes++;
        exempt = true;
      },
    )));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('battery-banner')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('battery-banner-fix')));
    await t.pumpAndSettle();
    // On a Samsung the exact taps come first.
    expect(fixes, 0);
    expect(find.text(batteryBannerText('samsung')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('battery-banner-fix-now')));
    await t.pumpAndSettle();
    expect(fixes, 1);
    expect(find.byKey(const ValueKey<String>('battery-banner')), findsNothing);
  });

  testWidgets('other phones go straight to the setting; the words explain and lead to all steps', (WidgetTester t) async {
    int fixes = 0;
    await t.pumpWidget(host(BatteryBanner(
      read: () async => const BatteryBannerState(exempt: false, manufacturer: 'Google'),
      onFix: () async => fixes++,
    )));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('battery-banner-fix')));
    await t.pumpAndSettle();
    expect(fixes, 1);
    await t.tap(find.text('Your updates may arrive late'));
    await t.pumpAndSettle();
    expect(find.text(batteryBannerText('Google')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('battery-banner-checklist')), findsOneWidget);
  });

  testWidgets('shows nothing when the state cannot be read', (WidgetTester t) async {
    await t.pumpWidget(host(BatteryBanner(read: () async => null)));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('battery-banner')), findsNothing);
  });
}
