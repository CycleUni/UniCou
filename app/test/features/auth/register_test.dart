import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  testWidgets('teacher sign-up: sends is_teacher, no approval wait', (tester) async {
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
    await tester.tap(find.widgetWithText(UButton, '註冊'));
    await tester.pumpAndSettle();
    expect(sent, {
      'email': 't@example.edu',
      'password': 'password123',
      'display_name': '王老師',
      'is_teacher': true,
      'turnstile_token': 'turnstile-ok',
    });
    expect(find.textContaining('以教師身分建立課程'), findsOneWidget);
    expect(find.textContaining('審核'), findsNothing);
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
    await tester.tap(find.widgetWithText(UButton, '註冊'));
    await tester.pumpAndSettle();
    expect(find.text('密碼太短'), findsOneWidget);
    expect(find.text('請輸入姓名'), findsOneWidget);
    expect(find.byKey(const ValueKey('register-done')), findsNothing);
  });
}
