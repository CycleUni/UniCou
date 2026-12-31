// "Confirm your identity" with shared accounts: the login page's own buttons, and CycleUni's page in a window of its own on
// the web or the system's browser in the apps (stand-ins here), so that the action behind the dialog goes on afterwards.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/account_center/account_center.dart';
import 'package:unicou_app/shared/auth/passkeys.dart';
import 'package:unicou_app/shared/school_sso/school_sso.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/fake_passkeys.dart';
import 'account_test.dart' show scrollTo;

const _config = AppConfig(accountCenterUrl: 'https://cycleuni.com/account/', googleEnabled: true, appleEnabled: true);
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
    browserSignInProvider.overrideWithValue(null),
    browserReauthProvider.overrideWithValue(null),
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

  Future<ProviderContainer> openDialog(WidgetTester tester, FakeApi api, {List<Override>? extra}) async {
    final c = await bootApp(tester, api, location: '/me/security', config: _config, extra: extra ?? web);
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

  Future<FakeApi> schoolApi({bool checkable = true, FakeResponse Function()? reauth}) => signedInApi({
    'GET /me/identities': (o) async => json({
      'identities': [
        {'provider': 'sso', 'email': 's1@school.edu'},
      ],
      'has_password': false,
      if (checkable) 'school_password': {'email': 's1@school.edu'},
    }),
    'POST /auth/logout-all': (o) async =>
        o.headers['Authorization'] == 'Bearer at2' ? const FakeResponse(204) : FakeResponse.error(401, 'auth.errRecentSignInRequired'),
    'POST /auth/reauth': (o) async => reauth?.call() ?? json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()}),
  });

  testWidgets('a school whose password can be checked: its field, under the school address', (tester) async {
    var down = true;
    final api = await schoolApi(
      reauth: () => down
          ? FakeResponse.error(503, 'auth.errSchoolUnreachable')
          : json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()}),
    );
    await openDialog(tester, api);
    expect(tester.widget<Text>(key('reauth-email')).data, 's1@school.edu');
    expect(find.text('學校密碼'), findsOneWidget);
    expect(key('account-center-button'), findsNothing);
    await tester.enterText(key('reauth-password'), 'school-pw');
    await tester.tap(key('reauth-sso'));
    await tester.pumpAndSettle();
    // Not a wrong password: said in words, and the dialog stays.
    expect(find.text('學校的系統沒有回應，請稍後再試'), findsOneWidget);
    down = false;
    await tester.tap(key('reauth-sso'));
    await tester.pumpAndSettle();
    expect(key('reauth-dialog'), findsNothing);
    expect(bodyOf(api.calls('POST', '/auth/reauth').last), {'provider': 'sso', 'password': 'school-pw'});
  });

  testWidgets('a school that signs in on its own page: CycleUni\'s page, no password field', (tester) async {
    await openDialog(tester, await schoolApi(checkable: false));
    expect(key('reauth-password'), findsNothing);
    expect(key('reauth-none'), findsNothing);
    await tester.tap(key('account-center-button'));
    await tester.pump();
    expect(opened.single, ('https://cycleuni.com/account/', null));
  });

  Future<(FakeApi, FakePasskeys)> withPasskey(
    WidgetTester tester, {
    FakePasskeys? device,
    bool registered = true,
    FakeResponse Function()? reauth,
  }) async {
    final api = await staleApi(linked: [], password: false, reauth: reauth);
    api.routes['GET /me/passkeys'] = (o) async => json({
      'results': [
        if (registered) {'id': 'k1', 'name': 'Phone', 'created_at': 1, 'last_used_at': null},
      ],
    });
    api.routes['POST /auth/reauth/passkey/options'] = (o) async => json({
      'challenge_id': 'c7',
      'options': {'challenge': 'abc'},
    });
    final used = device ?? FakePasskeys();
    await openDialog(tester, api, extra: [...web, passkeyDeviceProvider.overrideWithValue(used)]);
    return (api, used);
  }

  testWidgets('a passkey confirms: the sheet answers the challenge and the action goes on', (tester) async {
    final (api, device) = await withPasskey(tester);
    // The only way offered here: not the account center as well.
    expect(key('account-center-button'), findsNothing);
    expect(key('reauth-none'), findsNothing);
    await tester.tap(key('reauth-passkey'));
    await tester.pumpAndSettle();
    expect(device.asked.single.$1, 'get');
    expect(device.asked.single.$2, {'challenge': 'abc'});
    expect(bodyOf(api.calls('POST', '/auth/reauth').single), {
      'provider': 'passkey',
      'challenge_id': 'c7',
      'response': {'id': 'cred'},
    });
    expect(key('reauth-dialog'), findsNothing);
  });

  testWidgets('a closed sheet, a refused passkey and a device that cannot', (tester) async {
    final device = FakePasskeys(answer: null);
    final (api, _) = await withPasskey(tester, device: device, reauth: () => FakeResponse.error(401, 'auth.errPasskeyInvalid'));
    await tester.tap(key('reauth-passkey'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/auth/reauth'), isEmpty);
    device.answer = {'id': 'cred'};
    await tester.tap(key('reauth-passkey'));
    await tester.pumpAndSettle();
    expect(key('reauth-dialog'), findsOneWidget);
    expect(find.descendant(of: key('reauth-dialog'), matching: key('error-banner')), findsOneWidget);
    device.error = PasskeyDevice.unavailable;
    await tester.tap(key('reauth-passkey'));
    await tester.pumpAndSettle();
    // Said in words, and CycleUni's page is the way.
    expect(find.text('這裡無法使用通行密鑰，請改用其他方式，例如帳號中心。'), findsOneWidget);
    expect(key('account-center-button'), findsOneWidget);
  });

  testWidgets('no passkey button without a passkey, or where the device cannot use one', (tester) async {
    await withPasskey(tester, registered: false);
    expect(key('reauth-passkey'), findsNothing);
    expect(key('account-center-button'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await withPasskey(tester, device: FakePasskeys(here: false));
    expect(key('reauth-passkey'), findsNothing);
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

  group('the apps', () {
    late List<String?> methods;
    late Completer<bool> trip;
    final apps = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS, TargetPlatform.windows});

    // The stand-in does what the real trip does once the browser has answered.
    List<Override> inBrowser() {
      methods = [];
      trip = Completer();
      return [
        browserReauthProvider.overrideWithValue((session, {method}) async {
          methods.add(method);
          if (!await trip.future) return false;
          await session.reauthenticateAtAccountCenter(code: 'the-code', verifier: 'the-verifier', redirectUri: 'the-callback');
          return true;
        }),
      ];
    }

    testWidgets('Google or Apple opens CycleUni in the browser, and the action behind the dialog goes on', (tester) async {
      final api = await staleApi(password: false);
      final c = await openDialog(tester, api, extra: inBrowser());
      expect(key('apple-button'), findsOneWidget);
      await tester.tap(key('google-button'));
      await tester.pump();
      expect(methods, ['google']);
      expect(tester.widget<UButton>(key('google-button')).onPressed, isNull);
      trip.complete(true);
      await tester.pumpAndSettle();
      expect(bodyOf(api.calls('POST', '/auth/reauth').single), {
        'provider': 'account_center',
        'code': 'the-code',
        'code_verifier': 'the-verifier',
        'redirect_uri': 'the-callback',
      });
      expect(c.read(authStateProvider), isA<SignedOut>());
    }, variant: apps);

    testWidgets('closed there: the dialog stays and works', (tester) async {
      final api = await staleApi();
      await openDialog(tester, api, extra: inBrowser());
      await tester.tap(key('google-button'));
      await tester.pump();
      trip.complete(false);
      await tester.pumpAndSettle();
      expect(key('reauth-dialog'), findsOneWidget);
      expect(tester.widget<UButton>(key('google-button')).onPressed, isNotNull);
      expect(api.calls('POST', '/auth/reauth'), isEmpty);
    }, variant: apps);

    testWidgets('while the browser has it the dialog can be cancelled: Windows never hears that the page was closed', (tester) async {
      final api = await staleApi();
      await openDialog(tester, api, extra: inBrowser());
      await tester.tap(key('google-button'));
      await tester.pump();
      await tester.tap(key('reauth-cancel'));
      await tester.pumpAndSettle();
      expect(key('reauth-dialog'), findsNothing);
      trip.complete(false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }, variant: apps);

    testWidgets('another account there is said in the dialog', (tester) async {
      final api = await staleApi(reauth: () => FakeResponse.error(403, 'auth.errReauthWrongAccount'));
      await openDialog(tester, api, extra: inBrowser());
      await tester.tap(key('apple-button'));
      trip.complete(true);
      await tester.pumpAndSettle();
      expect(key('reauth-dialog'), findsOneWidget);
      expect(find.descendant(of: key('reauth-dialog'), matching: key('error-banner')), findsOneWidget);
    }, variant: apps);
  });
}
