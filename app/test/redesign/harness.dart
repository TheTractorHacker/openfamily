import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/theme/app_theme.dart';

/// Screenshot harness for the redesign: draws a real screen the way the reference images in
/// the mockup set are drawn (390 x 844 at pixel ratio 1, dark, Inter and the icon font really
/// loaded) and writes a PNG, so the two can be laid side by side.
///
/// Nothing runs unless an output directory is given, so in CI every [shotTest] is skipped:
///
///     OF_SHOTS=/tmp/shots flutter test test/redesign/settings_shot_test.dart
///     flutter test --dart-define=OF_SHOTS=/tmp/shots test/redesign/settings_shot_test.dart
///
/// Never commit the PNGs.
const String _define = String.fromEnvironment('OF_SHOTS');
final String? shotDir = _define.isNotEmpty ? _define : Platform.environment['OF_SHOTS'];

/// The mockups' frame.
const Size kMockSize = Size(390, 844);

bool _fontsLoaded = false;

/// Loads every font of the app bundle (Inter, OrbitlyIcons, MaterialIcons...) and a real
/// monospace face when the machine has one. Without this, tests draw boxes.
Future<void> loadShotFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  final List<dynamic> manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
  for (final dynamic f in manifest) {
    final Map<String, dynamic> family = f as Map<String, dynamic>;
    final FontLoader loader = FontLoader(family['family'] as String);
    for (final dynamic font in family['fonts'] as List<dynamic>) {
      loader.addFont(rootBundle.load((font as Map<String, dynamic>)['asset'] as String));
    }
    await loader.load();
  }
  final FontLoader mono = FontLoader('monospace');
  bool any = false;
  for (final String p in <String>[
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
    '/System/Library/Fonts/Menlo.ttc',
  ]) {
    final File file = File(p);
    if (!file.existsSync()) continue;
    any = true;
    mono.addFont(Future<ByteData>.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  if (any) await mono.load();
}

/// Draws [screen] and writes `<name>.png`. Returns the file, or null without [shotDir].
///
/// * [height]: taller than 844 for a page the mockups split in two (`Settings2`).
/// * [pushed]: true puts the screen on top of another route, so it has its back button; false
///   for root tabs and full pages. It is ignored for [open].
/// * [open]: called with a context once [screen] is up, to open a sheet or a dialog on it.
/// * [before]: runs after the first frame, for taps and scrolling before the picture.
/// * [dark], [accent], [textScale], [padding] (system bars): zero bars and dark by default,
///   like the mockups.
Future<File?> shoot(
  WidgetTester tester,
  String name,
  Widget screen, {
  double width = 390,
  double height = 844,
  bool dark = true,
  Color? accent,
  double textScale = 1,
  EdgeInsets padding = EdgeInsets.zero,
  bool pushed = true,
  void Function(BuildContext context)? open,
  Future<void> Function(WidgetTester tester)? before,
}) async {
  await loadShotFonts();
  final bool shadows = debugDisableShadows;
  debugDisableShadows = false;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  final FakeViewPadding bars =
      FakeViewPadding(left: padding.left, top: padding.top, right: padding.right, bottom: padding.bottom);
  tester.view.padding = bars;
  tester.view.viewPadding = bars;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  try {
    final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
    final GlobalKey shot = GlobalKey();
    final GlobalKey page = GlobalKey();
    final Widget keyed = KeyedSubtree(key: page, child: screen);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          navigatorKey: nav,
          debugShowCheckedModeBanner: false,
          theme: buildLightTheme(accent: accent),
          darkTheme: buildDarkTheme(accent: accent),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: pushed ? const Scaffold() : keyed,
        ),
      ),
    );
    if (pushed) {
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => keyed));
    }
    await _settle(tester);
    if (before != null) {
      await before(tester);
      await _settle(tester);
    }
    if (open != null) {
      open(page.currentContext!);
      await _settle(tester);
    }
    final String? dir = shotDir;
    if (dir == null) return null;
    final RenderRepaintBoundary box = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return await tester.runAsync<File>(() async {
      final ui.Image image = await box.toImage();
      final ByteData data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      final File out = File('$dir/$name.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(data.buffer.asUint8List());
      return out;
    });
  } finally {
    debugDisableShadows = shadows;
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  }
}

/// Lets futures land and transitions end without `pumpAndSettle`, which never returns on a
/// screen with a spinner or a pulsing skeleton.
Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  // Decode images (photos, map placeholders).
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pump();
}

/// A widget test that only runs when an output directory is given.
void shotTest(String name, Future<void> Function(WidgetTester tester) body) =>
    testWidgets('shot: $name', body, skip: shotDir == null);
