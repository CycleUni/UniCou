import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/routing/router.dart';

import '../../helpers/fake_api.dart';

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
  testWidgets('a signed-in account that has not accepted lands on /consent, keeps its target, and continues after agreeing', (
    tester,
  ) async {
    final api = await signedInApi({
      'POST /me/terms': (o) async {
        expect(bodyOf(o), {'version': '2026-12-03'});
        return json(_me(acceptedAt: 1));
      },
      'GET /courses': (o) async => json({'results': <Object>[]}),
    }, me: _me());
    final c = await bootApp(tester, api, location: '/courses', config: _legalConfig);
    expect(currentPath(c), '/consent?from=%2Fcourses');
    expect(find.text('服務條款與隱私權政策'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('legal-privacy')));
    await tester.tap(find.byKey(const ValueKey('legal-terms')));
    expect(api.opened, [('https://legal.example/privacy', '隱私權政策'), ('https://legal.example/terms', '服務條款')]);

    await tester.tap(find.byKey(const ValueKey('consent-accept')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/me/terms'), hasLength(1));
    expect(currentPath(c), '/courses');
    expect((c.read(authStateProvider) as SignedIn).termsAccepted, isTrue);
  });

  testWidgets('an accepted account never sees /consent', (tester) async {
    final api = await signedInApi({}, me: _me(acceptedAt: 1));
    final c = await bootApp(tester, api, location: '/consent', config: _legalConfig);
    expect(currentPath(c), '/home');
  });

  testWidgets('outdated version: the account is re-read and the error shown; the next try sends the new version', (tester) async {
    var version = '2026-12-03';
    final sent = <Object?>[];
    final api = await signedInApi({
      'POST /me/terms': (o) async {
        sent.add(bodyOf(o)['version']);
        if (sent.length == 1) {
          version = '2027-01-01';
          return FakeResponse.error(409, 'auth.errTermsOutdated');
        }
        return json(_me(acceptedAt: 1, version: version));
      },
    }, me: _me());
    api.routes['GET /me'] = (o) async => json(_me(version: version));
    final c = await bootApp(tester, api, location: '/consent', config: _legalConfig);
    await tester.tap(find.byKey(const ValueKey('consent-accept')));
    await tester.pumpAndSettle();
    expect(find.text('條款已更新，請重新閱讀後再同意'), findsOneWidget);
    expect(currentPath(c), '/consent');
    await tester.tap(find.byKey(const ValueKey('consent-accept')));
    await tester.pumpAndSettle();
    expect(sent, ['2026-12-03', '2027-01-01']);
    expect(currentPath(c), '/home');
  });

  testWidgets('terms required mid-session (they changed): back to /consent', (tester) async {
    var accepted = true;
    final api = await signedInApi({'GET /courses': (o) async => FakeResponse.error(403, 'auth.errTermsRequired')});
    api.routes['GET /me'] = (o) async => json(_me(acceptedAt: accepted ? 1 : null));
    final c = await bootApp(tester, api, location: '/home', config: _legalConfig);
    accepted = false;
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    expect(currentPath(c), startsWith('/consent'));
  });

  testWidgets('signing out from /consent', (tester) async {
    final api = await signedInApi({'POST /auth/logout': (o) async => FakeResponse(204, null)}, me: _me());
    final c = await bootApp(tester, api, location: '/consent', config: _legalConfig);
    await tester.tap(find.byKey(const ValueKey('consent-logout')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/login');
  });

  testWidgets('the login page links the documents', (tester) async {
    final api = FakeApi({});
    await bootApp(tester, api, location: '/login', config: _legalConfig);
    await tester.tap(find.byKey(const ValueKey('legal-terms')));
    expect(api.opened, [('https://legal.example/terms', '服務條款')]);
    expect(find.byKey(const ValueKey('legal-privacy')), findsOneWidget);
  });

  testWidgets('no links without URLs', (tester) async {
    await bootApp(tester, FakeApi({}), location: '/login');
    expect(find.byKey(const ValueKey('legal-privacy')), findsNothing);
    expect(find.byKey(const ValueKey('legal-terms')), findsNothing);
  });

  testWidgets('the account menu links the documents', (tester) async {
    final api = await signedInApi({}, me: _me(acceptedAt: 1));
    await bootApp(tester, api, location: '/me', config: _legalConfig);
    final row = find.byKey(const ValueKey('account-legal-privacy'));
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(row);
    expect(api.opened, [('https://legal.example/privacy', '隱私權政策')]);
  });

  test('a server without `terms` asks for nothing', () {
    expect(SignedIn.fromJson(meJson()).termsAccepted, isTrue);
    expect(SignedIn.fromJson(_me()).termsAccepted, isFalse);
    expect(SignedIn.fromJson(_me(acceptedAt: 5)).termsAccepted, isTrue);
  });
}
