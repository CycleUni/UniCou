import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/account_center/account_center.dart';
import 'package:unicou_app/shared/school_sso/school_sso.dart';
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

  testWidgets('started without a connection: says so and offers to try again', (tester) async {
    final answers = [AppConfig.unreached, testConfig];
    await bootApp(
      tester,
      FakeApi({}),
      location: '/login',
      config: AppConfig.unreached,
      extra: [appConfigLoaderProvider.overrideWithValue(() async => answers.removeAt(0))],
    );
    expect(find.textContaining('請檢查網路連線'), findsOneWidget);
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

  group('opened while the settings are still on their way', () {
    const shared = AppConfig(passwordSignIn: true, webAuthMode: 'cookie', accountCenterUrl: 'https://cycleuni.com/account/');
    // The second answer: not the same object, or setting it again would go unnoticed.
    const again = AppConfig(
      passwordSignIn: true,
      webAuthMode: 'cookie',
      accountCenterUrl: 'https://cycleuni.com/account/',
      supportEmail: 'help@example.edu',
    );
    late Completer<AppConfig> late, retry;
    late List<String> prompted;

    /// The page with nothing known yet.
    Future<FakeApi> open(WidgetTester tester) async {
      late = Completer();
      retry = Completer();
      prompted = [];
      final api = FakeApi({
        'GET /status': (o) async => json({'status': 'ok', 'notice': null, 'sso_schools': <Object>[]}),
      });
      await bootApp(
        tester,
        api,
        location: '/login',
        config: AppConfig.unreached,
        lateConfig: late.future,
        extra: [
          appConfigLoaderProvider.overrideWithValue(() => retry.future),
          accountCenterPromptProvider.overrideWithValue((center) {
            prompted.add(center);
            return null;
          }),
          // The password form instead of CycleUni's page.
          browserSignInProvider.overrideWithValue(null),
        ],
      );
      expect(find.textContaining('請檢查網路連線'), findsOneWidget);
      expect(prompted, isEmpty);
      return api;
    }

    testWidgets('the form comes by itself when they arrive', (tester) async {
      final api = await open(tester);
      final statusReads = api.calls('GET', '/status').length;
      late.complete(shared);
      await tester.pumpAndSettle();
      expect(find.textContaining('請檢查網路連線'), findsNothing);
      expect(find.byKey(const ValueKey('login-email')), findsOneWidget);
      // What a successful Retry does as well.
      expect(prompted, [shared.accountCenterUrl]);
      expect(api.calls('POST', '/auth/passkey/options'), hasLength(1));
      expect(api.calls('GET', '/status').length, statusReads + 1);
    });

    testWidgets('Retry got them first: the late answer starts nothing again', (tester) async {
      final api = await open(tester);
      final statusReads = api.calls('GET', '/status').length;
      await tester.tap(find.widgetWithText(UButton, '重試'));
      await tester.pump();
      retry.complete(shared);
      await tester.pumpAndSettle();
      late.complete(again);
      await tester.pumpAndSettle();
      expect(prompted, [shared.accountCenterUrl]);
      expect(api.calls('POST', '/auth/passkey/options'), hasLength(1));
      expect(api.calls('GET', '/status').length, statusReads + 1);
    });

    testWidgets('they arrive while Retry is asking: its answer starts nothing again and leaves a running sign-in alone', (tester) async {
      final signIn = Completer<FakeResponse>();
      final api = await open(tester);
      api.routes['POST /auth/login'] = (o) => signIn.future;
      await tester.tap(find.widgetWithText(UButton, '重試'));
      await tester.pump();
      late.complete(shared);
      await pumpFrames(tester);
      bool? usable() => tester.widget<UTextField>(find.byKey(const ValueKey('login-email'))).enabled;
      expect(usable(), isTrue);
      await fillLogin(tester);
      await tester.tap(find.widgetWithText(UButton, '登入'));
      await pumpFrames(tester);
      expect(usable(), isFalse);
      retry.complete(again);
      await pumpFrames(tester);
      expect(usable(), isFalse);
      expect(prompted, [shared.accountCenterUrl]);
      signIn.complete(FakeResponse.error(401, 'auth.errInvalidCredentials'));
      await tester.pumpAndSettle();
      expect(usable(), isTrue);
    });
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
    // The button works again.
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

  testWidgets('a local development server shows its password form, with no e-mail-only links', (tester) async {
    await bootApp(tester, FakeApi({}), location: '/login');
    expect(find.text('帳號密碼登入'), findsOneWidget);
    expect(find.byKey(const ValueKey('login-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('go-forgot-password')), findsNothing);
  });

  testWidgets('schools with their own sign-in get a button each, above the development password form', (tester) async {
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
    expect(find.byKey(const ValueKey('login-email')), findsOneWidget);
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

  testWidgets('without the server offering it there is no password form', (tester) async {
    await bootApp(
      tester,
      FakeApi({}),
      location: '/login',
      config: const AppConfig(webAuthMode: 'cookie'),
    );
    expect(find.byKey(const ValueKey('login-email')), findsNothing);
    expect(find.byKey(const ValueKey('login-password')), findsNothing);
  });

  group('Google sign-in', () {
    const withGoogle = AppConfig(webAuthMode: 'cookie', googleClientId: 'web.apps.googleusercontent.com');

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
    const withApple = AppConfig(webAuthMode: 'cookie', appleEnabled: true);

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
      expect(find.text('使用 Apple 登入'), findsOneWidget);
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
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('iOS without Apple configured on the server: no Apple button', (tester) async {
      await bootApp(tester, FakeApi({}), location: '/login');
      expect(find.byKey(const ValueKey('apple-button')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
