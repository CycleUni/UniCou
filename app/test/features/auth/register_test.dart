import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  testWidgets('teacher application: sends is_teacher and explains the approval wait', (tester) async {
    Map<String, dynamic>? sent;
    final api = FakeApi({
      'POST /auth/register': (o) async {
        sent = bodyOf(o);
        return json({'status': 'pending_verification'}, 202);
      },
    });
    await bootApp(tester, api, location: '/register');
    await tester.enterText(find.byKey(const ValueKey('register-name')), '王老師');
    await tester.enterText(find.byKey(const ValueKey('register-email')), 't@example.edu');
    await tester.enterText(find.byKey(const ValueKey('register-password')), 'password123');
    await tester.tap(find.byKey(const ValueKey('register-teacher')));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '註冊'));
    await tester.pumpAndSettle();
    expect(sent, {
      'email': 't@example.edu',
      'password': 'password123',
      'display_name': '王老師',
      'is_teacher': true,
      'turnstile_token': 'turnstile-ok',
    });
    expect(find.textContaining('教師身分需等待管理員審核'), findsOneWidget);
  });

  testWidgets('password too short is shown under the password field', (tester) async {
    final api = FakeApi({
      'POST /auth/register': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'password': 'auth.validation.passwordTooShort', 'display_name': 'auth.validation.displayNameRequired'},
        },
      ),
    });
    await bootApp(tester, api, location: '/register');
    await tester.enterText(find.byKey(const ValueKey('register-email')), 't@example.edu');
    await tester.tap(find.widgetWithText(FilledButton, '註冊'));
    await tester.pumpAndSettle();
    expect(find.text('密碼太短'), findsOneWidget);
    expect(find.text('請輸入姓名'), findsOneWidget);
    expect(find.byKey(const ValueKey('register-done')), findsNothing);
  });
}
