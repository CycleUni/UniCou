import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/turnstile/turnstile.dart';

import '../../helpers/fake_api.dart';

Future<void> fillLogin(WidgetTester tester, {String email = 't@example.edu', String password = 'password123'}) async {
  await tester.enterText(find.byKey(const ValueKey('login-email')), email);
  await tester.enterText(find.byKey(const ValueKey('login-password')), password);
}

void main() {
  testWidgets('signed out deep link → login → back to the deep link after signing in', (tester) async {
    final api = FakeApi({
      'POST /auth/login': (o) async {
        expect(bodyOf(o), containsPair('turnstile_token', 'turnstile-ok'));
        expect(bodyOf(o), containsPair('email', 't@example.edu'));
        return json({'access_token': 'at', 'refresh_token': 'rt', 'user': meJson()});
      },
      'GET /courses': (o) async => json({'results': <Object>[]}),
    });
    final c = await bootApp(tester, api, location: '/me');
    expect(currentPath(c), startsWith('/login'));
    await fillLogin(tester);
    await tester.tap(find.text('登入').last);
    await tester.pumpAndSettle();
    expect(currentPath(c), '/me');
  });

  testWidgets('wrong password: translated banner, a fresh challenge, form usable again', (tester) async {
    var attempts = 0;
    final api = FakeApi({
      'POST /auth/login': (o) async {
        attempts++;
        return FakeResponse.error(401, 'auth.errInvalidCredentials');
      },
    });
    await bootApp(tester, api, location: '/login');
    await fillLogin(tester);
    await tester.tap(find.widgetWithText(FilledButton, '登入'));
    await tester.pumpAndSettle();
    expect(find.text('帳號或密碼錯誤'), findsOneWidget);
    // New turnstile token → the button works again.
    await tester.tap(find.widgetWithText(FilledButton, '登入'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
  });

  testWidgets('validation errors land under their fields', (tester) async {
    final api = FakeApi({
      'POST /auth/login': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'email': 'common.validation.invalidEmail'},
        },
      ),
    });
    await bootApp(tester, api, location: '/login');
    await fillLogin(tester, email: 'nope');
    await tester.tap(find.widgetWithText(FilledButton, '登入'));
    await tester.pumpAndSettle();
    expect(find.text('Email 格式不正確'), findsOneWidget);
    expect(find.byKey(const ValueKey('error-banner')), findsNothing);
  });

  testWidgets('429 shows a countdown from the server wait', (tester) async {
    final api = FakeApi({
      'POST /auth/login': (o) async => FakeResponse.error(429, 'common.errRateLimited', extra: {'wait': 30}),
    });
    await bootApp(tester, api, location: '/login');
    await fillLogin(tester);
    await tester.tap(find.widgetWithText(FilledButton, '登入'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(find.text('請在 30 秒後再試'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('請在 29 秒後再試'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('session-ended notice is shown on the login page', (tester) async {
    final api = FakeApi({});
    final c = await bootApp(tester, api, location: '/login');
    c.read(sessionNoticeProvider.notifier).show(SessionNotice.ended);
    await tester.pumpAndSettle();
    expect(find.text('已在其他裝置登出或工作階段失效，請重新登入'), findsOneWidget);
  });

  group('the challenge has no token yet (UniBooks: submit waits for it)', () {
    late List<ValueChanged<String?>> challenges;
    TurnstileBuilder byHand() {
      challenges = [];
      return (siteKey, onToken) {
        challenges.add(onToken);
        return const SizedBox(width: 300, height: 0);
      };
    }

    testWidgets('the button works; the attempt goes out once the token comes', (tester) async {
      final api = FakeApi({
        'POST /auth/login': (o) async {
          expect(bodyOf(o), containsPair('turnstile_token', 'late-token'));
          return json({'access_token': 'at', 'refresh_token': 'rt', 'user': meJson()});
        },
        'GET /courses': (o) async => json({'results': <Object>[]}),
      });
      await bootApp(tester, api, location: '/login', turnstile: byHand());
      await fillLogin(tester);
      final button = find.byType(FilledButton).first;
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      await tester.tap(button);
      await tester.pump();
      expect(api.calls('POST', '/auth/login'), isEmpty);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      challenges.last('late-token');
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/auth/login'), hasLength(1));
    });

    testWidgets('a check that fails while waiting says so and sends nothing', (tester) async {
      final api = FakeApi({});
      await bootApp(tester, api, location: '/login', turnstile: byHand());
      await fillLogin(tester);
      await tester.tap(find.byType(FilledButton).first);
      await tester.pump();
      challenges.last(null);
      await tester.pumpAndSettle();
      expect(find.text('機器人驗證失敗，請再試一次'), findsOneWidget);
      expect(api.calls('POST', '/auth/login'), isEmpty);
      // Trying again starts a fresh challenge.
      expect(find.byKey(const ValueKey('turnstile-0')), findsOneWidget);
      await tester.tap(find.byType(FilledButton).first);
      await tester.pump();
      expect(find.byKey(const ValueKey('turnstile-1')), findsOneWidget);
    });
  });

  testWidgets('without a Turnstile site key the form fails closed', (tester) async {
    final api = FakeApi({});
    await bootApp(
      tester,
      api,
      location: '/login',
      config: const AppConfig(turnstileSiteKey: '', webAuthMode: 'cookie'),
    );
    expect(find.text('人機驗證暫時無法使用，請稍後再試'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '登入')).onPressed, isNull);
  });

  group('Google sign-in', () {
    const withGoogle = AppConfig(turnstileSiteKey: 'test-key', webAuthMode: 'cookie', googleClientId: 'web.apps.googleusercontent.com');

    testWidgets('no client id: no Google button', (tester) async {
      await bootApp(tester, FakeApi({}), location: '/login');
      expect(find.byKey(const ValueKey('google-sign-in')), findsNothing);
    });

    testWidgets('the Google ID token signs in through POST /auth/google', (tester) async {
      final api = FakeApi({
        'POST /auth/google': (o) async {
          expect(bodyOf(o), containsPair('credential', 'google-id-token'));
          expect(bodyOf(o), contains('client'));
          return json({'access_token': 'at', 'refresh_token': 'rt', 'user': meJson()}, 201);
        },
        'GET /courses': (o) async => json({'results': <Object>[]}),
      });
      final c = await bootApp(tester, api, location: '/me', config: withGoogle);
      expect(currentPath(c), startsWith('/login'));
      await tester.tap(find.byKey(const ValueKey('fake-google')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me');
    });

    testWidgets('a refused Google sign-in shows the translated error', (tester) async {
      final api = FakeApi({'POST /auth/google': (o) async => FakeResponse.error(409, 'auth.errGoogleAccountMismatch')});
      await bootApp(tester, api, location: '/login', config: withGoogle);
      await tester.tap(find.byKey(const ValueKey('fake-google')));
      await tester.pumpAndSettle();
      expect(find.text('此 Email 的帳號已連結另一個 Google 帳號'), findsOneWidget);
    });

    testWidgets('register offers "sign up with Google"', (tester) async {
      await bootApp(tester, FakeApi({}), location: '/register', config: withGoogle);
      expect(find.text('google-sign-up'), findsOneWidget);
    });
  });
}
