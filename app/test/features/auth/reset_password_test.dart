import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

const token = 'reset-token-0123456789abcdef';

void main() {
  testWidgets('login → forgot password → Turnstile + email → neutral confirmation', (tester) async {
    final api = FakeApi({
      'POST /auth/password/forgot': (o) async {
        expect(bodyOf(o), {'email': 's@example.edu', 'turnstile_token': 'turnstile-ok'});
        return json({'status': 'sent_if_applicable'}, 202);
      },
    });
    final c = await bootApp(tester, api);
    expect(currentPath(c), startsWith('/login'));
    await tester.tap(find.text('忘記密碼？'));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/reset-password');
    expect(find.text('忘記密碼'), findsWidgets);
    expect(find.byKey(const ValueKey('reset-link-expired')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('forgot-email')), 's@example.edu');
    await tester.tap(find.widgetWithText(UButton, '寄送重設連結'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('forgot-sent')), findsOneWidget);
    expect(api.calls('POST', '/auth/password/forgot'), hasLength(1));
    await tester.tap(find.byKey(const ValueKey('forgot-go-login')));
    await tester.pumpAndSettle();
    expect(currentPath(c), startsWith('/login'));
  });

  testWidgets('forgot password: an error gets a fresh Turnstile challenge and stays on the form', (tester) async {
    var n = 0;
    final api = FakeApi({
      'POST /auth/password/forgot': (o) async => ++n == 1
          ? FakeResponse.error(
              400,
              'common.errValidation',
              extra: {
                'fields': {'email': 'common.validation.invalidEmail'},
              },
            )
          : json({'status': 'sent_if_applicable'}, 202),
    });
    await bootApp(tester, api, location: '/reset-password');
    await tester.enterText(find.byKey(const ValueKey('forgot-email')), 'nope');
    await tester.tap(find.widgetWithText(UButton, '寄送重設連結'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('forgot-sent')), findsNothing);
    expect(find.byKey(const ValueKey('turnstile-1')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('forgot-email')), 's@example.edu');
    await tester.tap(find.widgetWithText(UButton, '寄送重設連結'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('forgot-sent')), findsOneWidget);
  });

  testWidgets('reset link (#token=) sets the new password, then login shows a notice (no session)', (tester) async {
    final api = FakeApi({
      'POST /auth/password/reset': (o) async {
        expect(bodyOf(o), {'token': token, 'password': 'newpassword1'});
        return const FakeResponse(204);
      },
    });
    final c = await bootApp(tester, api, extra: [launchFragmentProvider.overrideWithValue('token=$token')], location: '/reset-password');
    expect(find.text('重設密碼'), findsWidgets);
    await tester.enterText(find.byKey(const ValueKey('reset-password')), 'newpassword1');
    await tester.enterText(find.byKey(const ValueKey('reset-confirm')), 'newpassword1');
    await tester.tap(find.widgetWithText(UButton, '重設密碼'));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/login');
    expect(find.byKey(const ValueKey('session-notice')), findsOneWidget);
    expect(find.text('密碼已重設，請用新密碼登入。'), findsOneWidget);
    expect(c.read(authStateProvider), isA<SignedOut>());
    expect(api.store.accessToken, isNull);
  });

  testWidgets('mismatched confirmation never reaches the API', (tester) async {
    final api = FakeApi({});
    await bootApp(tester, api, extra: [launchFragmentProvider.overrideWithValue('token=$token')], location: '/reset-password');
    await tester.enterText(find.byKey(const ValueKey('reset-password')), 'newpassword1');
    await tester.enterText(find.byKey(const ValueKey('reset-confirm')), 'other');
    await tester.tap(find.widgetWithText(UButton, '重設密碼'));
    await tester.pumpAndSettle();
    expect(find.text('兩次輸入的密碼不一致'), findsOneWidget);
    expect(api.calls('POST', '/auth/password/reset'), isEmpty);
  });

  testWidgets('a too-short password is explained next to the field', (tester) async {
    final api = FakeApi({
      'POST /auth/password/reset': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'password': 'auth.validation.passwordTooShort'},
        },
      ),
    });
    await bootApp(tester, api, extra: [launchFragmentProvider.overrideWithValue('token=$token')], location: '/reset-password');
    await tester.enterText(find.byKey(const ValueKey('reset-password')), 'short');
    await tester.enterText(find.byKey(const ValueKey('reset-confirm')), 'short');
    await tester.tap(find.widgetWithText(UButton, '重設密碼'));
    await tester.pumpAndSettle();
    expect(find.text('密碼太短'), findsOneWidget);
    expect(find.byKey(const ValueKey('reset-password')), findsOneWidget);
  });

  testWidgets('used or expired link → request a new one', (tester) async {
    final api = FakeApi({'POST /auth/password/reset': (o) async => FakeResponse.error(400, 'auth.errInvalidToken')});
    await bootApp(tester, api, extra: [launchFragmentProvider.overrideWithValue('token=$token')], location: '/reset-password');
    await tester.enterText(find.byKey(const ValueKey('reset-password')), 'newpassword1');
    await tester.enterText(find.byKey(const ValueKey('reset-confirm')), 'newpassword1');
    await tester.tap(find.widgetWithText(UButton, '重設密碼'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reset-link-expired')), findsOneWidget);
    expect(find.byKey(const ValueKey('forgot-email')), findsOneWidget);
  });
}
