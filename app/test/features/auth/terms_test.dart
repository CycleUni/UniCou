import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/config/env.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import 'login_test.dart' show fillLogin;

const _legalConfig = AppConfig(
  passwordSignIn: true,
  privacyUrl: 'https://legal.example/privacy',
  termsUrl: 'https://legal.example/terms',
  termsVersion: '2026-12-03',
);

Map<String, dynamic> _me({Object? acceptedAt, String version = '2026-12-03'}) => {
  ...meJson(),
  'terms': {'version': version, 'accepted_at': acceptedAt},
};

void main() {
  testWidgets('the login page says signing in is agreeing, and links both documents', (tester) async {
    final api = FakeApi({});
    await bootApp(tester, api, location: '/login', config: _legalConfig);
    expect(find.textContaining('登入即表示同意', findRichText: true), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('legal-terms')));
    await tester.tap(find.byKey(const ValueKey('legal-privacy')));
    expect(api.opened, [('https://legal.example/terms', '服務條款'), ('https://legal.example/privacy', '隱私權政策')]);
  });

  // Production's configuration: the documents are the help centre's own pages, given as anyone opens them.
  testWidgets('documents of the help centre open in embed mode, like About', (tester) async {
    const config = AppConfig(passwordSignIn: true, privacyUrl: '${Env.aboutBase}/privacy', termsUrl: '${Env.aboutBase}/terms');
    final api = FakeApi({});
    await bootApp(tester, api, location: '/login', config: config);
    await tester.tap(find.byKey(const ValueKey('legal-terms')));
    await tester.tap(find.byKey(const ValueKey('legal-privacy')));
    expect(api.opened, [('${Env.aboutBase}/terms?embed&theme=light', '服務條款'), ('${Env.aboutBase}/privacy?embed&theme=light', '隱私權政策')]);
  });

  testWidgets('the consent page opens them the same way, in English', (tester) async {
    const config = AppConfig(privacyUrl: '${Env.aboutBase}/privacy', termsUrl: '${Env.aboutBase}/terms');
    final api = (await signedInApi({}, me: _me()))..language = LanguagePref.en;
    await bootApp(tester, api, location: '/courses', config: config);
    await tester.tap(find.byKey(const ValueKey('consent-terms')));
    await tester.tap(find.byKey(const ValueKey('consent-privacy')));
    expect(
      [for (final (url, _) in api.opened) url],
      ['${Env.aboutBase}/en/terms?embed&theme=light', '${Env.aboutBase}/en/privacy?embed&theme=light'],
    );
  });

  testWidgets('the legal links are keyboard focusable and open with Enter', (tester) async {
    final api = FakeApi({});
    await bootApp(tester, api, location: '/login', config: _legalConfig);
    bool onTerms() {
      var found = false;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        found = e.widget.key == const ValueKey('legal-terms');
        return !found;
      });
      return found;
    }

    for (var i = 0; i < 40 && !onTerms(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(onTerms(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(api.opened, [('https://legal.example/terms', '服務條款')]);
  });

  testWidgets('without URLs from the server the documents are the help centre pages; About is not on the login page', (tester) async {
    final api = FakeApi({});
    await bootApp(tester, api, location: '/login');
    await tester.tap(find.byKey(const ValueKey('legal-terms')));
    await tester.tap(find.byKey(const ValueKey('legal-privacy')));
    expect(api.opened, [('${Env.aboutBase}/terms?embed&theme=light', '服務條款'), ('${Env.aboutBase}/privacy?embed&theme=light', '隱私權政策')]);
    expect(find.text('關於 UniCou'), findsNothing);
  });

  testWidgets('signing in accepts the current version, then goes on', (tester) async {
    final api = FakeApi({
      'POST /auth/login': (o) async => json({'access_token': 'at', 'refresh_token': 'rt', 'user': _me()}),
      'POST /me/terms': (o) async {
        expect(bodyOf(o), {'version': '2026-12-03'});
        return json(_me(acceptedAt: 1));
      },
    });
    final c = await bootApp(tester, api, location: '/login', config: _legalConfig);
    await fillLogin(tester);
    await tester.tap(find.widgetWithText(UButton, '登入'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/me/terms'), hasLength(1));
    expect(currentPath(c), '/home');
    expect((c.read(authStateProvider) as SignedIn).termsAccepted, isTrue);
  });

  testWidgets('an account that already accepted is not asked again', (tester) async {
    final api = FakeApi({
      'POST /auth/login': (o) async => json({'access_token': 'at', 'refresh_token': 'rt', 'user': _me(acceptedAt: 1)}),
    });
    final c = await bootApp(tester, api, location: '/login', config: _legalConfig);
    await fillLogin(tester);
    await tester.tap(find.widgetWithText(UButton, '登入'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/me/terms'), isEmpty);
    expect(currentPath(c), '/home');
  });

  testWidgets('version bumped during sign-in: re-read and the new version sent once', (tester) async {
    final sent = <Object?>[];
    final api = FakeApi({
      'POST /auth/login': (o) async => json({'access_token': 'at', 'refresh_token': 'rt', 'user': _me()}),
      'POST /me/terms': (o) async {
        sent.add(bodyOf(o)['version']);
        return sent.length == 1 ? FakeResponse.error(409, 'auth.errTermsOutdated') : json(_me(acceptedAt: 1, version: '2027-01-01'));
      },
      'GET /me': (o) async => json(_me(version: '2027-01-01')),
    });
    final c = await bootApp(tester, api, location: '/login', config: _legalConfig);
    await fillLogin(tester);
    await tester.tap(find.widgetWithText(UButton, '登入'));
    await tester.pumpAndSettle();
    expect(sent, ['2026-12-03', '2027-01-01']);
    expect(currentPath(c), '/home');
  });

  testWidgets('accepting fails: still signed out, the error on the form', (tester) async {
    final api = FakeApi({
      'POST /auth/login': (o) async => json({'access_token': 'at', 'refresh_token': 'rt', 'user': _me()}),
      'POST /me/terms': (o) async => FakeResponse.error(500, 'common.errInternal'),
    });
    final c = await bootApp(tester, api, location: '/login', config: _legalConfig);
    await fillLogin(tester);
    await tester.tap(find.widgetWithText(UButton, '登入'));
    await tester.pumpAndSettle();
    expect(c.read(authStateProvider), isA<SignedOut>());
    expect(currentPath(c), startsWith('/login'));
    expect(api.store.accessToken, isNull);
  });

  testWidgets('the documents changed since the last sign-in: the consent page, still signed in', (tester) async {
    final api = await signedInApi({}, me: _me());
    final c = await bootApp(tester, api, location: '/courses', config: _legalConfig);
    expect(currentPath(c), startsWith('/consent'));
    expect(c.read(authStateProvider), isA<SignedIn>());
    expect(api.store.accessToken, isNotNull);
    expect(api.calls('POST', '/auth/logout'), isEmpty);
    expect(find.text('同意並繼續'), findsOneWidget);
    // A document that will not open is not a dead end: the page says whom to tell.
    expect(find.text('文件無法開啟時，請向提供本服務的學校或單位反映。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('consent-terms')));
    await tester.tap(find.byKey(const ValueKey('consent-privacy')));
    expect(api.opened, [('https://legal.example/terms', '服務條款'), ('https://legal.example/privacy', '隱私權政策')]);
  });

  testWidgets('consent page: shows the support mailbox when the site has one', (tester) async {
    final api = await signedInApi({}, me: _me());
    await bootApp(
      tester,
      api,
      location: '/courses',
      config: const AppConfig(supportEmail: 'help@example.edu'),
    );
    expect(find.text('文件無法開啟時，請寄送電子郵件至 help@example.edu。'), findsOneWidget);
  });

  testWidgets('agreeing on the consent page sends the version and goes on', (tester) async {
    final api = await signedInApi({
      'POST /me/terms': (o) async {
        expect(bodyOf(o), {'version': '2026-12-03'});
        return json(_me(acceptedAt: 1));
      },
    }, me: _me());
    final c = await bootApp(tester, api, location: '/', config: _legalConfig);
    expect(currentPath(c), startsWith('/consent'));
    await tester.tap(find.byKey(const ValueKey('consent-accept')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/me/terms'), hasLength(1));
    expect(currentPath(c), '/home');
    expect((c.read(authStateProvider) as SignedIn).termsAccepted, isTrue);
  });

  testWidgets('consent page: back to the page that was asked for once agreed', (tester) async {
    final api = await signedInApi({'POST /me/terms': (o) async => json(_me(acceptedAt: 1))}, me: _me());
    final c = await bootApp(tester, api, location: '/me', config: _legalConfig);
    expect(currentPath(c), startsWith('/consent'));
    await tester.tap(find.byKey(const ValueKey('consent-accept')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/me');
  });

  testWidgets('consent page: version bumped while open — the new version is fetched and asked again', (tester) async {
    final sent = <Object?>[];
    final api = await signedInApi({
      'POST /me/terms': (o) async {
        sent.add(bodyOf(o)['version']);
        return sent.length == 1 ? FakeResponse.error(409, 'auth.errTermsOutdated') : json(_me(acceptedAt: 1, version: '2027-01-01'));
      },
    }, me: _me());
    final c = await bootApp(tester, api, location: '/', config: _legalConfig);
    api.routes['GET /me'] = (o) async => json(_me(version: '2027-01-01'));
    await tester.tap(find.byKey(const ValueKey('consent-accept')));
    await tester.pumpAndSettle();
    expect(currentPath(c), startsWith('/consent'));
    expect(find.text('條款已更新，請閱讀最新條款後再同意'), findsOneWidget);
    expect((c.read(authStateProvider) as SignedIn).termsVersion, '2027-01-01');
    await tester.tap(find.byKey(const ValueKey('consent-accept')));
    await tester.pumpAndSettle();
    expect(sent, ['2026-12-03', '2027-01-01']);
    expect(currentPath(c), '/home');
  });

  testWidgets('signing out from the consent page goes to login', (tester) async {
    final api = await signedInApi({'POST /auth/logout': (o) async => FakeResponse(204, null)}, me: _me());
    final c = await bootApp(tester, api, location: '/home', config: _legalConfig);
    expect(currentPath(c), startsWith('/consent'));
    await tester.tap(find.byKey(const ValueKey('consent-logout')));
    await tester.pumpAndSettle();
    expect(c.read(authStateProvider), isA<SignedOut>());
    expect(currentPath(c), '/login');
    expect(api.calls('POST', '/auth/logout'), hasLength(1));
    expect(api.calls('POST', '/me/terms'), isEmpty);
  });

  testWidgets('terms required mid-session (they changed): the consent page, still signed in', (tester) async {
    var accepted = true;
    final api = await signedInApi({
      'GET /courses': (o) async => accepted ? json({'results': <Object>[]}) : FakeResponse.error(403, 'auth.errTermsRequired'),
    }, me: _me(acceptedAt: 1));
    final c = await bootApp(tester, api, location: '/home', config: _legalConfig);
    accepted = false;
    api.routes['GET /me'] = (o) async => json(_me(version: '2027-01-01'));
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    expect(currentPath(c), startsWith('/consent'));
    expect(c.read(authStateProvider), isA<SignedIn>());
    expect((c.read(authStateProvider) as SignedIn).termsVersion, '2027-01-01');
    expect(api.calls('POST', '/auth/logout'), isEmpty);
  });

  testWidgets('the account menu links the documents', (tester) async {
    final api = await signedInApi({}, me: _me(acceptedAt: 1));
    await bootApp(tester, api, location: '/me', config: _legalConfig);
    final row = find.byKey(const ValueKey('account-legal-privacy'));
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    // Clear of the bottom navigation bar, which the menu scrolls under.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(row);
    expect(api.opened, [('https://legal.example/privacy', '隱私權政策')]);
  });

  testWidgets('the account menu opens About, in the UI language', (tester) async {
    final api = (await signedInApi({}, me: _me(acceptedAt: 1)))..language = LanguagePref.en;
    await bootApp(tester, api, location: '/me');
    final row = find.byKey(const ValueKey('account-about'));
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    // Clear of the bottom navigation bar, which the menu scrolls under.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(row);
    expect(api.opened, [('${Env.aboutBase}/en/us?embed&theme=light', 'About UniCou')]);
  });

  test('a server without `terms` asks for nothing', () {
    expect(SignedIn.fromJson(meJson()).termsAccepted, isTrue);
    expect(SignedIn.fromJson(_me()).termsAccepted, isFalse);
    expect(SignedIn.fromJson(_me(acceptedAt: 5)).termsAccepted, isTrue);
  });
}
