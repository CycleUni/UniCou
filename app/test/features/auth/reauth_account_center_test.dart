// "Confirm your identity" on the web with shared accounts: the login page's own buttons, and CycleUni's page in a window
// of its own (a stand-in here), so that the action behind the dialog goes on afterwards.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/account_center/account_center.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import 'account_test.dart' show scrollTo;

const _config = AppConfig(
  turnstileSiteKey: 'k',
  webAuthMode: 'cookie',
  accountCenterUrl: 'https://cycleuni.com/account/',
  googleClientId: 'gid',
  appleEnabled: true,
);
const _back = AccountCenterReturn(code: 'the-code', verifier: 'the-verifier', redirectUri: 'https://unicou.app/login');

void main() {
  late List<(String, String?)> opened;
  late List<Completer<AccountCenterReturn?>> windows;
  late bool blocked;

  setUp(() {
    opened = [];
    windows = [];
    blocked = false;
  });

  final web = [
    accountCenterRedirectProvider.overrideWithValue(true),
    accountCenterPromptProvider.overrideWithValue((_) => null),
    accountCenterWindowProvider.overrideWithValue((center, {method}) {
      opened.add((center, method));
      if (blocked) return null;
      windows.add(Completer());
      return AccountCenterWindow(result: windows.last.future, cancel: () {});
    }),
  ];

  Future<FakeApi> staleApi({List<String> linked = const ['google', 'apple'], bool password = true, FakeResponse Function()? reauth}) =>
      signedInApi({
        'GET /me/identities': (o) async => json({
          'identities': [
            for (final p in linked) {'provider': p, 'email': 'me@example.com'},
          ],
          'has_password': password,
        }),
        'POST /auth/logout-all': (o) async =>
            o.headers['Authorization'] == 'Bearer at2' ? const FakeResponse(204) : FakeResponse.error(401, 'auth.errRecentSignInRequired'),
        'POST /auth/reauth': (o) async => reauth?.call() ?? json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()}),
      });

  Future<ProviderContainer> openDialog(WidgetTester tester, FakeApi api) async {
    final c = await bootApp(tester, api, location: '/me/security', config: _config, extra: web);
    await scrollTo(tester, find.byKey(const ValueKey('logout-all')));
    await tester.tap(find.byKey(const ValueKey('logout-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reauth-dialog')), findsOneWidget);
    return c;
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  /// What tells a button apart: its kind, height, icon and words.
  List<Object?> look(WidgetTester tester, String k) {
    final b = tester.widget<UButton>(key(k));
    return [b.runtimeType, b.icon, (b.label as Text).data, b.expand, tester.getSize(key(k)).height];
  }

  testWidgets('the buttons are the login page\'s', (tester) async {
    await bootApp(tester, FakeApi({}), location: '/login', config: _config, extra: web);
    final login = [look(tester, 'apple-button'), look(tester, 'google-button')];
    await tester.pumpWidget(const SizedBox());
    await openDialog(tester, await staleApi());
    expect([look(tester, 'apple-button'), look(tester, 'google-button')], login);
    // The CycleUni password has its field here, so there is no third button for it.
    expect(key('account-center-button'), findsNothing);
    expect(key('reauth-password'), findsOneWidget);
  });

  testWidgets('Google: its window answers, and the action behind the dialog goes on', (tester) async {
    final api = await staleApi();
    final c = await openDialog(tester, api);
    await tester.tap(key('google-button'));
    await tester.pump();
    expect(opened, [('https://cycleuni.com/account/', 'google')]);
    // While the window is open everything here still works (the person may have closed it).
    expect(tester.widget<UButton>(key('apple-button')).onPressed, isNotNull);
    windows.single.complete(_back);
    await tester.pumpAndSettle();
    expect(bodyOf(api.calls('POST', '/auth/reauth').single), {
      'provider': 'account_center',
      'code': 'the-code',
      'code_verifier': 'the-verifier',
      'redirect_uri': 'https://unicou.app/login',
    });
    expect(c.read(authStateProvider), isA<SignedOut>());
  });

  testWidgets('an earlier window, or one cancelled there, changes nothing', (tester) async {
    final api = await staleApi();
    await openDialog(tester, api);
    await tester.tap(key('google-button'));
    await tester.pump();
    await tester.tap(key('apple-button'));
    await tester.pump();
    windows.first.complete(_back);
    windows.last.complete(null);
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/auth/reauth'), isEmpty);
    expect(key('reauth-dialog'), findsOneWidget);
  });

  testWidgets('a blocked window and another account are said in the dialog', (tester) async {
    await openDialog(tester, await staleApi(reauth: () => FakeResponse.error(403, 'auth.errReauthWrongAccount')));
    blocked = true;
    await tester.tap(key('google-button'));
    await tester.pumpAndSettle();
    expect(key('reauth-blocked'), findsOneWidget);
    blocked = false;
    await tester.tap(key('google-button'));
    await tester.pump();
    expect(key('reauth-blocked'), findsNothing);
    windows.single.complete(_back);
    await tester.pumpAndSettle();
    expect(key('reauth-dialog'), findsOneWidget);
    expect(find.byType(UButton).hitTestable(), findsWidgets);
  });

  testWidgets('no password, or a password that is not enough: CycleUni\'s page itself', (tester) async {
    await openDialog(tester, await staleApi(linked: [], password: false));
    await tester.tap(key('account-center-button'));
    await tester.pump();
    expect(opened.single, ('https://cycleuni.com/account/', null));
    await tester.pumpWidget(const SizedBox());
    await openDialog(tester, await staleApi(linked: [], reauth: () => FakeResponse.error(403, 'auth.errSecondFactorRequired')));
    expect(key('account-center-button'), findsNothing);
    await tester.enterText(key('reauth-password'), 'pw');
    await tester.tap(key('reauth-sso'));
    await tester.pumpAndSettle();
    expect(key('account-center-button'), findsOneWidget);
  });
}
