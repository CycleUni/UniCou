import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/turnstile/turnstile.dart';
import 'package:unicou_app/shared/ui/ui.dart';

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

  testWidgets('started without a connection: says so and offers to try again, not a failed bot check', (tester) async {
    final answers = [AppConfig.unreached, testConfig];
    await bootApp(
      tester,
      FakeApi({}),
      location: '/login',
      config: AppConfig.unreached,
      extra: [appConfigLoaderProvider.overrideWithValue(() async => answers.removeAt(0))],
    );
    expect(find.textContaining('請檢查網路連線'), findsOneWidget);
    expect(find.textContaining('人機驗證'), findsNothing);
    expect(find.byKey(const ValueKey('login-email')), findsNothing);
    // Still nothing: the page stays, usable.
    await tester.tap(find.widgetWithText(UButton, '重試'));
    await tester.pumpAndSettle();
    expect(find.textContaining('請檢查網路連線'), findsOneWidget);
    await tester.tap(find.widgetWithText(UButton, '重試'));
    await tester.pumpAndSettle();
    expect(find.textContaining('請檢查網路連線'), findsNothing);
    expect(find.byKey(const ValueKey('login-email')), findsOneWidget);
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
    await tester.tap(find.widgetWithText(UButton, '登入'));
    await tester.pumpAndSettle();
    expect(find.text('帳號或密碼錯誤'), findsOneWidget);
    // New turnstile token → the button works again.
    await tester.tap(find.widgetWithText(UButton, '登入'));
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
    await tester.tap(find.widgetWithText(UButton, '登入'));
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
    await tester.tap(find.widgetWithText(UButton, '登入'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(find.text('請在 30 秒後再試'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('請在 29 秒後再試'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without Google the school SSO form shows directly, with no stand-in hint or e-mail-only links', (tester) async {
    await bootApp(tester, FakeApi({}), location: '/login');
    expect(find.text('帳號密碼登入'), findsOneWidget);
    expect(find.byKey(const ValueKey('login-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('sso-open')), findsNothing);
    expect(find.byKey(const ValueKey('sso-hint')), findsNothing);
    expect(find.byKey(const ValueKey('go-forgot-password')), findsNothing);
  });

  testWidgets('schools with their own sign-in get a button each; the e-mail form folds behind "or"', (tester) async {
    final api = FakeApi({
      'GET /status': (o) async => json({
        'status': 'ok',
        'notice': null,
        'sso_schools': [
          {'id': 's1', 'name': '甲大學', 'button_label': '校務系統帳號'},
          {'id': 's2', 'name': '乙大學', 'button_label': null},
        ],
      }),
    });
    await bootApp(tester, api, location: '/login');
    expect(find.widgetWithText(UButton, '校務系統帳號'), findsOneWidget);
    expect(find.widgetWithText(UButton, '使用乙大學帳號登入'), findsOneWidget);
    expect(find.byKey(const ValueKey('sso-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('login-email')), findsNothing);
  });

  testWidgets('session-ended notice is shown on the login page', (tester) async {
    final api = FakeApi({});
    final c = await bootApp(tester, api, location: '/login');
    c.read(sessionNoticeProvider.notifier).show(SessionNotice.ended);
    await tester.pumpAndSettle();
    expect(find.text('已在其他裝置登出或工作階段失效，請重新登入'), findsOneWidget);
  });

  testWidgets('one message at a time: a failed sign-in replaces the signed-out notice in the same slot', (tester) async {
    final api = FakeApi({'POST /auth/login': (o) async => FakeResponse.error(401, 'auth.errInvalidCredentials')});
    final c = await bootApp(tester, api, location: '/login');
    c.read(sessionNoticeProvider.notifier).show(SessionNotice.signedOut);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('session-notice')), findsOneWidget);
    final slot = tester.getTopLeft(find.byKey(const ValueKey('session-notice')));
    await fillLogin(tester);
    await tester.tap(find.widgetWithText(UButton, '登入'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('session-notice')), findsNothing);
    expect(find.byKey(const ValueKey('error-banner')), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const ValueKey('error-banner'))), slot);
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
      final button = find.byType(UButton).first;
      expect(tester.widget<UButton>(button).onPressed, isNotNull);
      await tester.tap(button);
      await tester.pump();
      expect(api.calls('POST', '/auth/login'), isEmpty);
      expect(find.byType(USpinner), findsWidgets);
      challenges.last('late-token');
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/auth/login'), hasLength(1));
    });

    testWidgets('a check that fails while waiting says so and sends nothing', (tester) async {
      final api = FakeApi({});
      await bootApp(tester, api, location: '/login', turnstile: byHand());
      await fillLogin(tester);
      await tester.tap(find.byType(UButton).first);
      await tester.pump();
      challenges.last(null);
      await tester.pumpAndSettle();
      expect(find.text('人機驗證失敗，請再試一次。'), findsOneWidget);
      expect(api.calls('POST', '/auth/login'), isEmpty);
      // Trying again starts a fresh challenge.
      expect(find.byKey(const ValueKey('turnstile-0')), findsOneWidget);
      await tester.tap(find.byType(UButton).first);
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
    expect(tester.widget<UButton>(find.widgetWithText(UButton, '登入')).onPressed, isNull);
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
      await tester.tap(find.byKey(const ValueKey('google-button')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me');
    });

    testWidgets('a refused Google sign-in shows the translated error', (tester) async {
      final api = FakeApi({'POST /auth/google': (o) async => FakeResponse.error(409, 'auth.errGoogleAccountMismatch')});
      await bootApp(tester, api, location: '/login', config: withGoogle);
      await tester.tap(find.byKey(const ValueKey('google-button')));
      await tester.pumpAndSettle();
      expect(find.text('此 Email 的帳號已連結另一個 Google 帳號'), findsOneWidget);
    });

    const offer = {
      'rebind_token': 'rebind-token-123456789',
      'email': 's@example.edu',
      'methods': ['google', 'sso'],
    };

    testWidgets('a conflict offers to switch the link; the account password proves it and signs in', (tester) async {
      final api = FakeApi({
        'POST /auth/google': (o) async => FakeResponse.error(409, 'auth.errGoogleAccountMismatch', extra: offer),
        'POST /auth/rebind': (o) async {
          expect(bodyOf(o), containsPair('rebind_token', 'rebind-token-123456789'));
          expect(bodyOf(o), containsPair('proof', {'provider': 'sso', 'password': 'pw-123'}));
          expect(bodyOf(o), contains('client'));
          return json({'access_token': 'at', 'refresh_token': 'rt', 'user': meJson()});
        },
        'GET /courses': (o) async => json({'results': <Object>[]}),
      });
      final c = await bootApp(tester, api, location: '/me', config: withGoogle);
      await tester.tap(find.byKey(const ValueKey('google-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rebind-dialog')), findsOneWidget);
      expect(find.text('s@example.edu'), findsOneWidget);
      // Asked first: nothing to verify with until the user chooses to switch.
      expect(find.byKey(const ValueKey('rebind-password')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('rebind-confirm')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('rebind-password')), 'pw-123');
      await tester.tap(find.byKey(const ValueKey('rebind-sso')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rebind-dialog')), findsNothing);
      expect(currentPath(c), '/me');
    });

    testWidgets('declining the switch changes nothing and stays on the login page', (tester) async {
      final api = FakeApi({'POST /auth/google': (o) async => FakeResponse.error(409, 'auth.errGoogleAccountMismatch', extra: offer)});
      final c = await bootApp(tester, api, location: '/login', config: withGoogle);
      await tester.tap(find.byKey(const ValueKey('google-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rebind-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rebind-dialog')), findsNothing);
      expect(api.calls('POST', '/auth/rebind'), isEmpty);
      expect(currentPath(c), startsWith('/login'));
    });

    testWidgets('a wrong proof keeps the dialog open with the error', (tester) async {
      final api = FakeApi({
        'POST /auth/google': (o) async => FakeResponse.error(409, 'auth.errGoogleAccountMismatch', extra: offer),
        'POST /auth/rebind': (o) async => FakeResponse.error(401, 'auth.errInvalidCredentials'),
      });
      await bootApp(tester, api, location: '/login', config: withGoogle);
      await tester.tap(find.byKey(const ValueKey('google-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rebind-confirm')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('rebind-password')), 'wrong');
      await tester.tap(find.byKey(const ValueKey('rebind-sso')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rebind-dialog')), findsOneWidget);
      expect(api.calls('POST', '/auth/rebind'), hasLength(1));
    });
  });

  group('Sign in with Apple', () {
    const withApple = AppConfig(turnstileSiteKey: 'test-key', webAuthMode: 'cookie', appleEnabled: true);

    testWidgets('iOS: the Apple button (Google\'s width) signs in through POST /auth/apple with nonce and name', (tester) async {
      final api = FakeApi({
        'POST /auth/apple': (o) async {
          expect(bodyOf(o), containsPair('credential', 'apple-id-token'));
          expect(bodyOf(o), containsPair('nonce', 'apple-raw-nonce'));
          expect(bodyOf(o), containsPair('name', '王小明'));
          expect(bodyOf(o), contains('client'));
          return json({'access_token': 'at', 'refresh_token': 'rt', 'user': meJson()}, 201);
        },
        'GET /courses': (o) async => json({'results': <Object>[]}),
      });
      final c = await bootApp(tester, api, location: '/me', config: withApple);
      expect(currentPath(c), startsWith('/login'));
      final apple = find.byKey(const ValueKey('apple-button'));
      expect(find.text('透過 Apple 登入'), findsOneWidget);
      expect(tester.getSize(apple), const Size(320, 44));
      await tester.tap(apple);
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('iOS: closing Apple\'s sheet sends nothing and shows no error', (tester) async {
      final api = FakeApi({})..appleCredential = null;
      await bootApp(tester, api, location: '/login', config: withApple);
      await tester.tap(find.byKey(const ValueKey('apple-button')));
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/auth/apple'), isEmpty);
      // Apple alone still keeps the school SSO form one tap away.
      expect(find.byKey(const ValueKey('sso-open')), findsOneWidget);
      expect(find.byKey(const ValueKey('login-email')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('iOS: a refused Apple sign-in shows the translated error', (tester) async {
      final api = FakeApi({'POST /auth/apple': (o) async => FakeResponse.error(401, 'auth.errAppleTokenInvalid')});
      await bootApp(tester, api, location: '/login', config: withApple);
      await tester.tap(find.byKey(const ValueKey('apple-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('error-banner')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Android: no Apple button even when the server has Apple', (tester) async {
      await bootApp(tester, FakeApi({}), location: '/login', config: withApple);
      expect(find.byKey(const ValueKey('apple-button')), findsNothing);
      expect(find.byKey(const ValueKey('login-email')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('iOS without Apple configured on the server: no Apple button', (tester) async {
      await bootApp(tester, FakeApi({}), location: '/login');
      expect(find.byKey(const ValueKey('apple-button')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
