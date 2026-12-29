// About: the source code link names the tag of the version that is running.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfamily/brand.dart';
import 'package:openfamily/screens/about_screen.dart';
import 'package:openfamily/services/app_compat.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/size_matrix.dart';

const String _front = 'github.com/TheTractorHacker/openfamily';
const String _tagged = '$_front/tree/v1.22.333';

Future<void> _openAbout(WidgetTester t, {double scale = 1}) async {
  await http.runWithClient(() async {
    await t.pumpWidget(scaled(const AboutScreen(), scale));
    await t.pumpAndSettle();
  }, () => MockClient((http.Request r) async => http.Response(jsonEncode(<String, String>{'version': '1.0.0'}), 200,
      headers: <String, String>{'content-type': 'application/json'})));
}

Future<String> _licenceText() async {
  final List<LicenseEntry> l =
      await LicenseRegistry.licenses.where((LicenseEntry e) => e.packages.contains(Brand.name)).toList();
  return l.single.paragraphs.map((LicenseParagraph p) => p.text).join(' ');
}

void main() {
  setUp(() {
    PackageInfo.setMockInitialValues(
        appName: 'Orbitly', packageName: 'test', version: '1.22.333', buildNumber: '1', buildSignature: '');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });
  tearDown(AppCompat.debugReset);

  test('a released x.y.z links to its tag, anything else to the front page', () {
    expect(Brand.sourceUrlFor('0.26.55'), '${Brand.sourceUrl}/tree/v0.26.55');
    expect(Brand.sourceUrlFor('1.0.0'), '${Brand.sourceUrl}/tree/v1.0.0');
    for (final String v in <String>[
      '',
      '1.2',
      '1.2.3.4',
      'v1.2.3',
      '1.2.3-rc.1',
      '1.2.3+45',
      ' 1.2.3',
      '1.2.3\n',
      '0.0.0-dev',
      '0.0.0',
    ]) {
      expect(Brand.sourceUrlFor(v), Brand.sourceUrl, reason: '"$v"');
    }
  });

  test('a local build (the pubspec version) links to the front page', () {
    final Match m = RegExp(r'^version:\s*([^+\s]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(Brand.sourceUrlFor(m.group(1)!), Brand.sourceUrl);
  });

  testWidgets('the row, the copied link and the licence pages name the running version', (WidgetTester t) async {
    setWindow(t, const Size(412, 2000));
    final List<String> copied = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (MethodCall call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map<Object?, Object?>)['text']! as String);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    AppCompat.debugSetVersion('1.22.333');
    await _openAbout(t);

    expect(find.text(_tagged), findsOneWidget);
    // The credit to the upstream project keeps its own address.
    expect(find.text('github.com/wheresfrank/openfamily'), findsOneWidget);
    await t.tap(find.text('Copy').first);
    await t.pump();
    expect(copied, <String>['https://$_tagged']);
    expect((await t.runAsync(_licenceText))!, contains('Source code of this version: https://$_tagged'));

    await t.tap(find.text('Open-source licenses'));
    await t.pumpAndSettle();
    expect(find.textContaining('https://$_tagged'), findsOneWidget);
  });

  testWidgets('without a version the link is the front page', (WidgetTester t) async {
    setWindow(t, const Size(412, 2000));
    AppCompat.debugSetVersion('');
    await _openAbout(t);
    expect(find.text(_front), findsOneWidget);
    expect(find.textContaining('/tree/'), findsNothing);
  });

  layoutMatrix('About with a tagged source link', (WidgetTester t, Size size, double scale) async {
    AppCompat.debugSetVersion('1.22.333');
    await _openAbout(t, scale: scale);
  });
}
