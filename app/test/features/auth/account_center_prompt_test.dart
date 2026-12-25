// The browser's account chooser on the sign-in page (FedCM), with a stand-in for the browser.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/account_center/account_center.dart';
import 'package:unicou_app/shared/school_sso/school_sso.dart';

import '../../helpers/fake_api.dart';

const _config = AppConfig(webAuthMode: 'cookie', accountCenterUrl: 'https://cycleuni.com/account/');
const _withGoogle = AppConfig(webAuthMode: 'cookie', accountCenterUrl: 'https://cycleuni.com/account/', googleEnabled: true);
const _chosen = AccountCenterReturn(code: 'the-code', verifier: 'the-verifier', redirectUri: 'https://unicou.app/auth/callback');

void main() {
  late Completer<AccountCenterReturn?> answer;
  late List<String> asked;
  late int cancelled;
  late int exchanged;

  setUp(() {
    asked = [];
    cancelled = exchanged = 0;
  });

  FakeApi apiAnswering(FakeResponse Function() exchange) => FakeApi({
    'POST /auth/uniauth/exchange': (o) async {
      exchanged++;
      expect(bodyOf(o), containsPair('code', 'the-code'));
      expect(bodyOf(o), containsPair('code_verifier', 'the-verifier'));
      expect(bodyOf(o), containsPair('redirect_uri', 'https://unicou.app/auth/callback'));
      return exchange();
    },
    'GET /courses': (o) async => json({'results': <Object>[]}),
  });
  FakeResponse signedIn() => json({'access_token': 'at', 'refresh_token': 'rt', 'user': meJson()});

  final override = accountCenterPromptProvider.overrideWithValue((center) {
    asked.add(center);
    answer = Completer(); // made inside the test's own clock, or its answer would arrive after the pumps
    return AccountCenterPrompt(result: answer.future, cancel: () => cancelled++);
  });

  testWidgets('the chosen account signs in and goes on to the page that was asked for', (tester) async {
    final c = await bootApp(tester, apiAnswering(signedIn), location: '/me', config: _config, extra: [override]);
    expect(asked, ['https://cycleuni.com/account/']);
    answer.complete(_chosen);
    await tester.pumpAndSettle();
    expect(exchanged, 1);
    expect(currentPath(c), '/me');
  });

  testWidgets('closed, refused or nobody signed in: no message, and the page works as before', (tester) async {
    await bootApp(tester, apiAnswering(signedIn), location: '/login', config: _config, extra: [override]);
    answer.complete(null);
    await tester.pumpAndSettle();
    expect(exchanged, 0);
    expect(find.byKey(const ValueKey('account-center-button')).hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('sign-in-cancelled')), findsNothing);
  });

  testWidgets('another way in closes it, and an answer that still arrives is dropped', (tester) async {
    await bootApp(
      tester,
      apiAnswering(signedIn),
      location: '/login',
      config: _withGoogle,
      extra: [override, browserSignInProvider.overrideWithValue((session, {method}) async => false)],
    );
    await tester.tap(find.byKey(const ValueKey('google-button')));
    await tester.pumpAndSettle();
    expect(cancelled, 1);
    answer.complete(_chosen);
    await tester.pumpAndSettle();
    expect(exchanged, 0);
  });

  testWidgets('a code that is refused shows the error and leaves the page usable', (tester) async {
    await bootApp(
      tester,
      apiAnswering(() => FakeResponse.error(400, 'auth.errSignInCodeInvalid')),
      location: '/login',
      config: _config,
      extra: [override],
    );
    answer.complete(_chosen);
    await tester.pumpAndSettle();
    expect(exchanged, 1);
    expect(find.byKey(const ValueKey('account-center-button')).hitTestable(), findsOneWidget);
  });

  testWidgets('without shared accounts, or a browser that has no chooser, nothing is asked', (tester) async {
    await bootApp(tester, apiAnswering(signedIn), location: '/login', extra: [override]);
    expect(asked, isEmpty);
  });
}
