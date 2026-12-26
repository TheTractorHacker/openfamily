import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfamily/models/security_models.dart';
import 'package:openfamily/screens/change_password_screen.dart';
import 'package:openfamily/screens/profile_screen.dart';
import 'package:openfamily/services/api_client.dart';
import 'package:openfamily/services/server_config.dart';
import 'package:openfamily/services/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_security_api.dart';

void main() {
  for (final bool totp in <bool>[true, false]) {
    testWidgets('Profile opens Change password, ${totp ? 'with' : 'without'} the two-factor code', (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      TokenStorage.resetForTest();
      FlutterSecureStorage.setMockInitialValues(<String, String>{'access_token_v2': 'a', 'refresh_token_v2': 'r'});
      SharedPreferences.setMockInitialValues(<String, Object>{'wb_api_base_url': 'https://example.test'});
      await ServerConfig.instance.load();
      ApiClient.invalidateConfig();
      final FakeSecurityApi api =
          FakeSecurityApi(account: AccountInfo(id: 'me', email: 'a@b.c', role: 'admin', totpEnabled: totp));
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(home: ProfileScreen(securityApi: api)));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Change password'));
        await tester.pumpAndSettle();
      }, () => MockClient((http.Request r) async => http.Response(
          '{"id":"me","name":"Me","email":"a@b.c","role":"admin","has_avatar":false}', 200,
          headers: <String, String>{'content-type': 'application/json'})));
      expect(find.byType(ChangePasswordScreen), findsOneWidget);
      expect(find.text('Authenticator or recovery code'), totp ? findsOneWidget : findsNothing);
    });
  }
}
