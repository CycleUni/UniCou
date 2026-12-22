import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/auth/account_page.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// The account page is a long list: bring [f] on screen first.
Future<void> scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

final l10nZh = AppLocalizationsZh();

void main() {
  group('layout (grouped like UniBooks)', () {
    testWidgets('phone: profile, then me / classes / preferences groups, sign out last; a section opens with a back button', (
      tester,
    ) async {
      // Tall enough that the whole menu stays built while its rows are compared.
      final c = await bootApp(tester, await signedInApi({}), location: '/me', size: const Size(390, 1100));
      for (final t in ['我的', '上課', '偏好', '個人資料', '登入與安全', '學校', '我的節次表', '推播通知', '語言', '登出']) {
        await scrollTo(tester, find.text(t));
        expect(find.text(t), findsOneWidget, reason: t);
      }
      double y(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
      expect(y('account-profile'), lessThan(y('account-school')));
      expect(y('account-notifications'), lessThan(y('logout')));
      // Section contents are not on the menu itself.
      expect(find.byKey(const ValueKey('sign-in-methods')), findsNothing);

      await scrollTo(tester, find.byKey(const ValueKey('account-security')));
      await tester.tap(find.byKey(const ValueKey('account-security')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me/security');
      // No identity linking here: linked sign-in methods are managed in the UniAuth account center.
      expect(find.byKey(const ValueKey('sign-in-methods')), findsNothing);
      // No password to change: school SSO is a sign-in method, not a password this app manages.
      expect(find.byKey(const ValueKey('current-password')), findsNothing);
      expect(find.byKey(const ValueKey('logout-all')), findsOneWidget);
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me');
      expect(find.byKey(const ValueKey('account-menu')), findsOneWidget);
    });

    testWidgets('wide: the menu beside the open section, the first one by default', (tester) async {
      final c = await bootApp(tester, await signedInApi({}), location: '/me', size: const Size(1280, 900));
      expect(find.byKey(const ValueKey('account-menu')), findsOneWidget);
      expect(find.byKey(const ValueKey('account-detail-profile')), findsOneWidget);
      expect(tester.widget<URow>(find.byKey(const ValueKey('account-profile'))).selected, isTrue);

      await tester.tap(find.byKey(const ValueKey('account-notifications')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me/notifications');
      expect(find.byKey(const ValueKey('account-menu')), findsOneWidget);
      expect(find.byKey(const ValueKey('account-detail-notifications')), findsOneWidget);
      expect(tester.widget<URow>(find.byKey(const ValueKey('account-notifications'))).selected, isTrue);
      // Back leaves the account page as a whole, not to the bare menu (which looks the same here).
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/home');
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      for (final (fromLink, size) in [
        (false, const Size(390, 1500)),
        (true, const Size(390, 1500)),
        (false, const Size(1280, 1500)),
        (true, const Size(1280, 1500)),
      ]) {
        testWidgets(
          'each section opens and goes back with its content on screen (${size.width.toInt()} px, link: $fromLink, ${platform.name})',
          (tester) async {
            debugDefaultTargetPlatformOverride = platform;
            final wide = size.width > 1000;
            final c = await bootApp(tester, await signedInApi(courseRoutes()), location: fromLink ? '/me' : null, size: size);
            if (!fromLink) {
              unawaited(c.read(routerProvider).push('/me'));
              await tester.pumpAndSettle();
            }
            for (final s in AccountSection.values) {
              final row = find.byKey(ValueKey('account-${s.path}'));
              expect(row, findsOneWidget, reason: s.path);
              await tester.tap(row);
              await tester.pumpAndSettle();
              expect(topPath(c), '/me/${s.path}');
              expect(find.text(s.label(l10nZh)), findsWidgets, reason: s.path);
              expect(tester.takeException(), isNull, reason: s.path);
              if (wide) continue;
              expect(row, findsNothing);
              await tester.tap(find.byType(UBackButton));
              await tester.pumpAndSettle();
              expect(topPath(c), '/me');
              expect(tester.getRect(row).top, lessThan(size.height));
            }
            await tester.tap(find.byType(UBackButton));
            await tester.pumpAndSettle();
            expect(find.byKey(const ValueKey('app-shell')), findsOneWidget);
            expect(find.byKey(const ValueKey('home-header')), findsOneWidget);
            debugDefaultTargetPlatformOverride = null;
          },
        );
      }
    }

    testWidgets('an unknown section goes to the menu', (tester) async {
      final c = await bootApp(tester, await signedInApi({}), location: '/me/nope');
      expect(currentPath(c), '/me');
    });
  });

  group('sync from the account centre', () {
    testWidgets('opening the account page pulls the name as the account centre holds it now, once a minute at most', (tester) async {
      var syncs = 0;
      final api = await signedInApi({
        'POST /me/sync': (o) async {
          syncs++;
          return json(meJson(name: '新名字'));
        },
      });
      final c = await bootApp(tester, api, location: '/me/profile', size: const Size(1280, 900));
      expect(syncs, 1);
      expect(c.read(authStateProvider), isA<SignedIn>().having((s) => s.displayName, 'displayName', '新名字'));
      // Moving between sections is not a new visit every time.
      c.read(routerProvider).go('/me/privacy');
      await tester.pumpAndSettle();
      expect(syncs, 1);
    });
  });

  group('confirming identity again (auth.errRecentSignInRequired)', () {
    /// `POST /auth/logout-all` refuses until a reauth went through, then succeeds with the new token.
    Future<FakeApi> staleApi({
      required bool google,
      required bool sso,
      bool apple = false,
      Future<FakeResponse> Function(RequestOptions o)? reauth,
    }) => signedInApi({
      'GET /me/identities': (o) async => json({
        'identities': [
          if (google) {'provider': 'google', 'email': 'me@gmail.com'},
          if (apple) {'provider': 'apple', 'email': 'me@privaterelay.appleid.com'},
        ],
        'has_password': sso,
      }),
      'POST /auth/logout-all': (o) async =>
          o.headers['Authorization'] == 'Bearer at2' ? const FakeResponse(204) : FakeResponse.error(401, 'auth.errRecentSignInRequired'),
      'POST /auth/reauth': reauth ?? (o) async => json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()}),
    });

    Future<ProviderContainer> tapLogoutAll(WidgetTester tester, FakeApi api, {AppConfig config = testConfig}) async {
      final c = await bootApp(tester, api, location: '/me/security', config: config);
      await scrollTo(tester, find.byKey(const ValueKey('logout-all')));
      await tester.tap(find.byKey(const ValueKey('logout-all')));
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets('the school password: the dialog opens by itself, then the action continues', (tester) async {
      final api = await staleApi(
        google: false,
        sso: true,
        reauth: (o) async {
          expect(bodyOf(o), {'provider': 'sso', 'password': 'pw'});
          return json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()});
        },
      );
      final c = await tapLogoutAll(tester, api);
      expect(find.byKey(const ValueKey('reauth-dialog')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('reauth-email'))).data, 'u1@example.edu');
      expect(find.byKey(const ValueKey('reauth-google')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('reauth-password')), 'pw');
      await tester.tap(find.byKey(const ValueKey('reauth-sso')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reauth-dialog')), findsNothing);
      // Sent again with the new session, and it went through: signed out everywhere.
      expect(api.calls('POST', '/auth/logout-all'), hasLength(2));
      expect(c.read(authStateProvider), isA<SignedOut>());
    });

    testWidgets('shared accounts: the password asked for is the CycleUni one', (tester) async {
      final api = await staleApi(google: false, sso: true);
      await tapLogoutAll(
        tester,
        api,
        config: const AppConfig(turnstileSiteKey: 'k', webAuthMode: 'cookie', accountCenterUrl: 'https://cycleuni.com/account/'),
      );
      expect(find.descendant(of: find.byKey(const ValueKey('reauth-dialog')), matching: find.text('CycleUni 帳號登入')), findsOneWidget);
      expect(find.byKey(const ValueKey('reauth-password')), findsOneWidget);
    });

    testWidgets('Apple (iOS): Sign in with Apple sends the identity token with its nonce, no name', (tester) async {
      final api = await staleApi(
        google: false,
        sso: false,
        apple: true,
        reauth: (o) async {
          expect(bodyOf(o), {'provider': 'apple', 'credential': 'apple-id-token', 'nonce': 'apple-raw-nonce'});
          return json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()});
        },
      );
      final c = await tapLogoutAll(
        tester,
        api,
        config: const AppConfig(turnstileSiteKey: 'k', webAuthMode: 'cookie', appleEnabled: true),
      );
      expect(find.byKey(const ValueKey('reauth-none')), findsNothing);
      expect(find.text('透過 Apple 登入'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reauth-apple')));
      await tester.pumpAndSettle();
      expect(c.read(authStateProvider), isA<SignedOut>());
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Apple linked but not offered on this device (Android): no Apple button', (tester) async {
      final api = await staleApi(google: false, sso: false, apple: true);
      await tapLogoutAll(
        tester,
        api,
        config: const AppConfig(turnstileSiteKey: 'k', webAuthMode: 'cookie', appleEnabled: true),
      );
      expect(find.byKey(const ValueKey('reauth-apple')), findsNothing);
      expect(find.byKey(const ValueKey('reauth-none')), findsOneWidget);
    });

    testWidgets('Google: one tap with the linked Google account', (tester) async {
      final api = await staleApi(
        google: true,
        sso: false,
        reauth: (o) async {
          expect(bodyOf(o), {'provider': 'google', 'credential': 'google-id-token', 'nonce': 'google-raw-nonce'});
          return json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()});
        },
      );
      final c = await tapLogoutAll(
        tester,
        api,
        config: const AppConfig(turnstileSiteKey: 'k', webAuthMode: 'cookie', googleClientId: 'gid'),
      );
      expect(find.byKey(const ValueKey('reauth-password')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('reauth-google')));
      await tester.pumpAndSettle();
      expect(c.read(authStateProvider), isA<SignedOut>());
    });

    testWidgets('a wrong password stays in the dialog; cancelling shows why nothing happened', (tester) async {
      final api = await staleApi(google: false, sso: true, reauth: (o) async => FakeResponse.error(401, 'auth.errInvalidCredentials'));
      final c = await tapLogoutAll(tester, api);
      await tester.enterText(find.byKey(const ValueKey('reauth-password')), 'nope');
      await tester.tap(find.byKey(const ValueKey('reauth-sso')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reauth-dialog')), findsOneWidget);
      expect(find.text('帳號或密碼錯誤'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reauth-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reauth-dialog')), findsNothing);
      expect(find.text('為了安全，請重新登入以確認身分後再試。', skipOffstage: false), findsOneWidget);
      expect(api.calls('POST', '/auth/logout-all'), hasLength(1));
      expect(c.read(authStateProvider), isA<SignedIn>());
    });

    testWidgets('no method usable here (Apple only): offers to sign out and in again', (tester) async {
      final api = await staleApi(google: false, sso: false);
      api.routes['POST /auth/logout'] = (o) async => const FakeResponse(204);
      final c = await tapLogoutAll(tester, api);
      expect(find.byKey(const ValueKey('reauth-none')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reauth-sign-out')));
      await tester.pumpAndSettle();
      expect(currentPath(c), startsWith('/login'));
    });
  });

  testWidgets('logout returns to login with a notice', (tester) async {
    final api = await signedInApi({'POST /auth/logout': (o) async => const FakeResponse(204)}, me: meJson(role: 'student'));
    final c = await bootApp(tester, api, location: '/me');
    await scrollTo(tester, find.byKey(const ValueKey('logout')));
    await tester.tap(find.byKey(const ValueKey('logout')));
    await tester.pumpAndSettle();
    expect(currentPath(c), startsWith('/login'));
    expect(find.text('已登出'), findsOneWidget);
  });
}
