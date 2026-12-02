import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

const token = 'activation-token-0123456789';

void main() {
  testWidgets('activation link (#token=) sets the password and signs in', (tester) async {
    final api = FakeApi({
      'POST /auth/activate': (o) async {
        expect(bodyOf(o), containsPair('token', token));
        expect(bodyOf(o), containsPair('password', 'newpassword1'));
        return json({'access_token': 'at', 'refresh_token': 'rt', 'user': meJson(role: 'student')});
      },
      'GET /courses': (o) async => json({'results': <Object>[]}),
    });
    final c = await bootApp(tester, api, extra: [launchFragmentProvider.overrideWithValue('token=$token')], location: '/activate');
    await tester.enterText(find.byKey(const ValueKey('activate-password')), 'newpassword1');
    await tester.enterText(find.byKey(const ValueKey('activate-confirm')), 'newpassword1');
    await tester.tap(find.widgetWithText(UButton, '設定密碼並登入'));
    await tester.pumpAndSettle();
    expect(c.read(authStateProvider), isA<SignedIn>());
    expect(currentPath(c), '/home');
  });

  testWidgets('mismatched confirmation never reaches the API', (tester) async {
    final api = FakeApi({});
    await bootApp(tester, api, extra: [launchFragmentProvider.overrideWithValue('token=$token')], location: '/activate');
    await tester.enterText(find.byKey(const ValueKey('activate-password')), 'newpassword1');
    await tester.enterText(find.byKey(const ValueKey('activate-confirm')), 'different');
    await tester.tap(find.widgetWithText(UButton, '設定密碼並登入'));
    await tester.pumpAndSettle();
    expect(find.text('兩次輸入的密碼不一致'), findsOneWidget);
    expect(api.calls('POST', '/auth/activate'), isEmpty);
  });

  testWidgets('expired link → resend activation form → neutral confirmation', (tester) async {
    final api = FakeApi({
      'POST /auth/activate': (o) async => FakeResponse.error(400, 'auth.errInvalidToken'),
      'POST /auth/activation/resend': (o) async {
        expect(bodyOf(o), {'email': 's@example.edu', 'turnstile_token': 'turnstile-ok'});
        return json({'status': 'sent_if_applicable'}, 202);
      },
    });
    await bootApp(tester, api, extra: [launchFragmentProvider.overrideWithValue('token=$token')], location: '/activate');
    await tester.enterText(find.byKey(const ValueKey('activate-password')), 'newpassword1');
    await tester.enterText(find.byKey(const ValueKey('activate-confirm')), 'newpassword1');
    await tester.tap(find.widgetWithText(UButton, '設定密碼並登入'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('activate-link-expired')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('resend-email')), 's@example.edu');
    await tester.tap(find.widgetWithText(UButton, '重寄啟用信'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('resend-sent')), findsOneWidget);
  });

  testWidgets('no token in the link goes straight to the resend form', (tester) async {
    await bootApp(tester, FakeApi({}), location: '/activate');
    expect(find.byKey(const ValueKey('resend-email')), findsOneWidget);
  });

  testWidgets('verify-email link verifies and offers the way back', (tester) async {
    final api = FakeApi({
      'POST /auth/verify-email': (o) async {
        expect(bodyOf(o), {'token': token});
        return json({'status': 'verified'});
      },
    });
    await bootApp(tester, api, extra: [launchFragmentProvider.overrideWithValue('token=$token')], location: '/verify-email');
    expect(find.byKey(const ValueKey('verify-done')), findsOneWidget);
    expect(find.text('回到登入'), findsOneWidget);
  });

  testWidgets('verify-email with a used link shows the translated error', (tester) async {
    final api = FakeApi({'POST /auth/verify-email': (o) async => FakeResponse.error(400, 'auth.errInvalidToken')});
    await bootApp(tester, api, extra: [launchFragmentProvider.overrideWithValue('token=$token')], location: '/verify-email');
    expect(find.text('連結無效或已過期'), findsOneWidget);
  });

  test('fragmentToken parses #token=', () {
    expect(fragmentToken('token=abc'), 'abc');
    expect(fragmentToken(''), isNull);
    expect(fragmentToken('other=1'), isNull);
  });
}
