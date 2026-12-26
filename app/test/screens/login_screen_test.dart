import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfamily/screens/login_screen.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/widgets/ds/ds.dart';
import 'package:shared_preferences/shared_preferences.dart';

bool _hidden(WidgetTester t, String label) => t
    .widget<EditableText>(find.descendant(of: find.widgetWithText(DsTextField, label), matching: find.byType(EditableText)))
    .obscureText;

void main() {
  testWidgets('the password stays hidden when the page turns into the two-step check', (WidgetTester t) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ServerConfig.instance.setUrl('https://home.example.com');
    await http.runWithClient(() async {
      await t.pumpWidget(const MaterialApp(home: LoginScreen()));
      await t.enterText(find.descendant(of: find.widgetWithText(DsTextField, 'Email'), matching: find.byType(EditableText)), 'alex@example.com');
      await t.enterText(find.descendant(of: find.widgetWithText(DsTextField, 'Password'), matching: find.byType(EditableText)), 'examplepass');
      expect(_hidden(t, 'Password'), isTrue);
      await t.tap(find.widgetWithText(DsPillButton, 'Sign in'));
      for (int i = 0; i < 5; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Two-step check'), findsOneWidget);
      expect(_hidden(t, 'Password'), isTrue);
      expect(_hidden(t, 'Email'), isFalse);
    }, () => MockClient((_) async => http.Response(jsonEncode(<String, String>{'error': '2FA code required'}), 401)));
  });

  testWidgets('a field whose place is taken by a password field hides it', (WidgetTester t) async {
    final TextEditingController email = TextEditingController(text: 'a@b.c');
    final TextEditingController password = TextEditingController(text: 'secret');
    addTearDown(email.dispose);
    addTearDown(password.dispose);
    Widget page(Widget field) => MaterialApp(home: Scaffold(body: ListView(children: <Widget>[field])));

    // The same element (no keys) goes from a shown password to an email to another password.
    await t.pumpWidget(page(DsTextField(label: 'Password', controller: password, obscure: true)));
    await t.tap(find.byTooltip('Show password'));
    await t.pump();
    expect(_hidden(t, 'Password'), isFalse);
    await t.pumpWidget(page(DsTextField(label: 'Email', controller: email)));
    expect(_hidden(t, 'Email'), isFalse);
    await t.pumpWidget(page(DsTextField(label: 'Password', controller: password, obscure: true)));
    expect(_hidden(t, 'Password'), isTrue);
  });
}
