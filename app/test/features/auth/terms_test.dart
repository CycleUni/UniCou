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
  turnstileSiteKey: 'test-key',
  webAuthMode: 'cookie',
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
    expect(find.textContaining('登入即表示您同意', findRichText: true), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('legal-terms')));
    await tester.tap(find.byKey(const ValueKey('legal-privacy')));
    expect(api.opened, [('https://legal.example/terms', '服務條款'), ('https://legal.example/privacy', '隱私權政策')]);
  });

  testWidgets('no notice without URLs, but About is always there', (tester) async {
    final api = FakeApi({});
    await bootApp(tester, api, location: '/login');
    expect(find.byKey(const ValueKey('legal-notice')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('about-link')));
    expect(api.opened, [('${Env.aboutBase}/us?embed&theme=light', '關於 UniCou')]);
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

  testWidgets('the documents changed since the last sign-in: back to login with a notice', (tester) async {
    final api = await signedInApi({'POST /auth/logout': (o) async => FakeResponse(204, null)}, me: _me());
    final c = await bootApp(tester, api, location: '/courses', config: _legalConfig);
    expect(currentPath(c), startsWith('/login'));
    expect(find.text('服務條款或隱私權政策已更新，重新登入即表示您同意新版本'), findsOneWidget);
  });

  testWidgets('terms required mid-session (they changed): back to login with a notice', (tester) async {
    var accepted = true;
    final api = await signedInApi({
      'GET /courses': (o) async => accepted ? json({'results': <Object>[]}) : FakeResponse.error(403, 'auth.errTermsRequired'),
      'POST /auth/logout': (o) async => FakeResponse(204, null),
    }, me: _me(acceptedAt: 1));
    final c = await bootApp(tester, api, location: '/home', config: _legalConfig);
    accepted = false;
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    expect(currentPath(c), startsWith('/login'));
    expect(find.text('服務條款或隱私權政策已更新，重新登入即表示您同意新版本'), findsOneWidget);
  });

  testWidgets('the account menu links the documents', (tester) async {
    final api = await signedInApi({}, me: _me(acceptedAt: 1));
    await bootApp(tester, api, location: '/me', config: _legalConfig);
    final row = find.byKey(const ValueKey('account-legal-privacy'));
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(row);
    expect(api.opened, [('https://legal.example/privacy', '隱私權政策')]);
  });

  testWidgets('the account menu opens About, in the UI language', (tester) async {
    final api = (await signedInApi({}, me: _me(acceptedAt: 1)))..language = LanguagePref.en;
    await bootApp(tester, api, location: '/me');
    final row = find.byKey(const ValueKey('account-about'));
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(row);
    expect(api.opened, [('${Env.aboutBase}/en/us?embed&theme=light', 'About UniCou')]);
  });

  test('a server without `terms` asks for nothing', () {
    expect(SignedIn.fromJson(meJson()).termsAccepted, isTrue);
    expect(SignedIn.fromJson(_me()).termsAccepted, isFalse);
    expect(SignedIn.fromJson(_me(acceptedAt: 5)).termsAccepted, isTrue);
  });
}
