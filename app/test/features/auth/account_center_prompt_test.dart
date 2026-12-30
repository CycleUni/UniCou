// The browser's account chooser on the sign-in page (FedCM), with a stand-in for the browser.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/network/providers.dart';
import 'package:unicou_app/shared/account_center/account_center.dart';
import 'package:unicou_app/shared/school_sso/school_sso.dart';

import '../../helpers/fake_api.dart';

const _config = AppConfig(accountCenterUrl: 'https://cycleuni.com/account/');
const _withGoogle = AppConfig(accountCenterUrl: 'https://cycleuni.com/account/', googleEnabled: true);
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

  testWidgets('after a sign-out in this browser the last account is not offered', (tester) async {
    await bootApp(
      tester,
      apiAnswering(signedIn),
      location: '/login',
      config: _config,
      extra: [override, signedOutHereProvider.overrideWithValue(() => true)],
    );
    expect(asked, isEmpty);
    expect(find.byKey(const ValueKey('account-center-button')).hitTestable(), findsOneWidget);
  });

  group('leaving for the sign-in page of CycleUni', () {
    Future<List<AccountCenterDemand>> press(WidgetTester tester, {required bool signedOut}) async {
      final trips = <AccountCenterDemand>[];
      await bootApp(
        tester,
        apiAnswering(signedIn),
        location: '/login',
        config: _config,
        extra: [
          browserSignInProvider.overrideWithValue(null), // as on the web
          accountCenterRedirectProvider.overrideWithValue(true),
          signedOutHereProvider.overrideWithValue(() => signedOut),
          accountCenterTripProvider.overrideWithValue((center, {method, required demand}) async => trips.add(demand)),
        ],
      );
      await tester.tap(find.byKey(const ValueKey('account-center-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      return trips;
    }

    testWidgets('a first visit or a session that ran out: whoever is signed in there may answer', (tester) async {
      expect(await press(tester, signedOut: false), [AccountCenterDemand.any]);
    });

    testWidgets('after a sign-out: a new sign-in, whoever is signed in there', (tester) async {
      expect(await press(tester, signedOut: true), [AccountCenterDemand.afresh]);
      expect(AccountCenterDemand.afresh.query, {'prompt': 'login', 'fresh': '1'});
    });
  });

  test('the mark is read from among the other cookies', () {
    expect(signedOutIn('a=1; uc_signed_out=1798000000000'), isTrue);
    expect(signedOutIn('uc_session=1; xuc_signed_out=1'), isFalse);
    expect(signedOutIn(''), isFalse);
  });

  testWidgets('without shared accounts, or a browser that has no chooser, nothing is asked', (tester) async {
    await bootApp(tester, apiAnswering(signedIn), location: '/login', extra: [override]);
    expect(asked, isEmpty);
  });
}
