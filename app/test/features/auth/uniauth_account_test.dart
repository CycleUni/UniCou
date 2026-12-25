import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/auth/account_pages.dart';
import 'package:unicou_app/shared/brand/apple_mark.dart';
import 'package:unicou_app/shared/brand/cycleuni_mark.dart';
import 'package:unicou_app/shared/brand/google_mark.dart';
import 'package:unicou_app/shared/school_sso/school_sso.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

/// What `GET /config` serves with AUTH_BACKEND=uniauth and an account center.
const uniauth = AppConfig(
  webAuthMode: 'cookie',
  accountCenterUrl: 'https://cycleuni.com/account/',
  registerUrl: 'https://cycleuni.com/account/register',
);

Override recordInto(List<String> opened) => openAccountPageProvider.overrideWithValue((url) async {
  opened.add(url);
  return true;
});

void main() {
  test('the sign-up page and the password form come from GET /config; neither without it', () {
    final c = AppConfig.fromJson({'register_url': 'https://cycleuni.com/account/register', 'password_sign_in': true});
    expect(c.registerUrl, 'https://cycleuni.com/account/register');
    expect(c.passwordSignIn, isTrue);
    expect(AppConfig.fromJson(const {}).registerUrl, '');
    expect(AppConfig.fromJson(const {}).passwordSignIn, isFalse);
  });

  testWidgets('sign-in page: sign up opens UniAuth’s page', (tester) async {
    final opened = <String>[];
    await bootApp(tester, FakeApi({}), location: '/login', config: uniauth, extra: [recordInto(opened)]);
    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    await tap('go-register');
    expect(opened, [uniauth.registerUrl]);
  });

  testWidgets('phones: every button opens CycleUni in the browser, like the web; no sheet of our own', (tester) async {
    final methods = <String?>[];
    final api = FakeApi({});
    final c = await bootApp(
      tester,
      api,
      location: '/login',
      config: const AppConfig(
        webAuthMode: 'cookie',
        accountCenterUrl: 'https://cycleuni.com/account/',
        googleEnabled: true,
        appleEnabled: true,
      ),
      extra: [
        browserSignInProvider.overrideWithValue((session, {method}) async {
          methods.add(method);
          return false;
        }),
      ],
    );
    expect(find.byKey(const ValueKey('login-password')), findsNothing);
    // Why the person is here is still said.
    c.read(sessionNoticeProvider.notifier).show(SessionNotice.ended);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('session-notice')), findsOneWidget);
    // Google first, Apple right below it and as large.
    Rect rect(String key) => tester.getRect(find.byKey(ValueKey(key)));
    expect(rect('google-button').bottom, lessThan(rect('apple-button').top));
    expect(rect('apple-button').bottom, lessThan(rect('account-center-button').top));
    expect(rect('apple-button').size, rect('google-button').size);
    // The marks stand under one another; the words are in the middle of the buttons.
    Rect inside(String key, Finder what) => tester.getRect(find.descendant(of: find.byKey(ValueKey(key)), matching: what));
    final left = inside('google-button', find.byType(GoogleMark)).left;
    expect(inside('apple-button', find.byType(AppleMark)).left, left);
    expect(inside('account-center-button', find.byType(CycleUniMark)).left, left);
    for (final key in ['google-button', 'apple-button', 'account-center-button']) {
      expect(inside(key, find.byType(Text)).center.dx, moreOrLessEquals(rect(key).center.dx, epsilon: 0.5));
    }
    for (final (button, method) in [('apple-button', 'apple'), ('google-button', 'google'), ('account-center-button', null)]) {
      await tester.tap(find.byKey(ValueKey(button)));
      await tester.pumpAndSettle();
      expect(methods.last, method);
      // Closed there: said so, and the page works.
      expect(find.byKey(const ValueKey('sign-in-cancelled')), findsOneWidget);
      expect(tester.widget<UButton>(find.byKey(ValueKey(button))).onPressed, isNotNull);
    }
    expect(methods, hasLength(3));
    expect([...api.calls('POST', '/auth/google'), ...api.calls('POST', '/auth/apple')], isEmpty);
  }, variant: TargetPlatformVariant.mobile());

  testWidgets('local accounts: the password form, and no sign-up', (tester) async {
    await bootApp(tester, FakeApi({}), location: '/login');
    expect(find.byKey(const ValueKey('login-password')), findsOneWidget);
    expect(find.byKey(const ValueKey('go-register')), findsNothing);
  });

  testWidgets('a link that cannot be opened says so; anything but https is never opened', (tester) async {
    await bootApp(
      tester,
      FakeApi({}),
      location: '/login',
      config: const AppConfig(webAuthMode: 'cookie', registerUrl: 'javascript:alert(1)'),
    );
    await tester.ensureVisible(find.byKey(const ValueKey('go-register')));
    await tester.tap(find.byKey(const ValueKey('go-register')));
    await tester.pumpAndSettle();
    expect(find.text('無法開啟網頁。請檢查網路連線後再試一次。'), findsOneWidget);
  });

  testWidgets('security settings: the account is managed in the account center, UniCou sessions stay here', (tester) async {
    final opened = <String>[];
    final api = await signedInApi({});
    await bootApp(tester, api, location: '/me/security', config: uniauth, extra: [recordInto(opened)]);
    expect(find.byKey(const ValueKey('sign-in-methods')), findsNothing);
    expect(find.byKey(const ValueKey('delete-account')), findsNothing);
    expect(find.byKey(const ValueKey('logout-all')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('account-center-manage')));
    await tester.tap(find.byKey(const ValueKey('account-center-delete')));
    await tester.pumpAndSettle();
    // The delete row opens the deletion section itself (App Store 5.1.1(v): a direct link).
    expect(opened, [uniauth.accountCenterUrl, '${uniauth.accountCenterUrl}#danger']);
  });

  testWidgets('profile: the name is changed in the account center; the student number is still saved here', (tester) async {
    final opened = <String>[];
    final me = {...meJson(role: 'student', name: '林同學'), 'default_student_no': 'B11001'};
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({
      'PATCH /me': (o) async {
        sent.add(bodyOf(o));
        return json({...me, ...bodyOf(o)});
      },
    }, me: me);
    await bootApp(tester, api, location: '/me/profile', config: uniauth, extra: [recordInto(opened)]);
    final name = tester.widget<TextField>(
      find.descendant(of: find.byKey(const ValueKey('profile-name')), matching: find.byType(TextField)),
    );
    expect(name.readOnly, isTrue);
    expect(find.text('姓名請至 CycleUni 帳號中心修改。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('profile-account-center')));
    await tester.pumpAndSettle();
    expect(opened, [uniauth.accountCenterUrl]);
    await tester.enterText(find.byKey(const ValueKey('profile-student-no')), 'B11002');
    await tester.tap(find.byKey(const ValueKey('profile-save')));
    await tester.pumpAndSettle();
    expect(sent.single, {'default_student_no': 'B11002'});
  });

  testWidgets('profile: an admin can take a course too, so their student number is saved here', (tester) async {
    await bootApp(
      tester,
      await signedInApi(
        {},
        me: meJson(role: 'admin', name: '管理者'),
      ),
      location: '/me/profile',
      config: uniauth,
    );
    expect(find.byKey(const ValueKey('profile-student-no')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-save')), findsOneWidget);
  });

  testWidgets('profile: a global ta has nothing to save here (the name is in the account center), so no save button', (tester) async {
    final me = meJson(role: 'ta', name: '助教'); // joins no course: no student number field
    final api = await signedInApi({}, me: me);
    await bootApp(tester, api, location: '/me/profile', config: uniauth);
    expect(find.byKey(const ValueKey('profile-name')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-student-no')), findsNothing);
    expect(find.byKey(const ValueKey('profile-save')), findsNothing);
  });

  testWidgets('username: the first one is typed here and saved; after that it is read-only with a link to the account center', (
    tester,
  ) async {
    final opened = <String>[];
    final me = meJson(role: 'student', name: '林同學');
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({
      'PATCH /me': (o) async {
        sent.add(bodyOf(o));
        return json({...me, ...bodyOf(o)});
      },
    }, me: me);
    await bootApp(tester, api, location: '/me/profile', config: uniauth, extra: [recordInto(opened)]);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('username-field')), 200, scrollable: find.byType(Scrollable).first);
    TextField field() =>
        tester.widget<TextField>(find.descendant(of: find.byKey(const ValueKey('username-field')), matching: find.byType(TextField)));
    expect(field().readOnly, isFalse);
    expect(find.text('只能在這裡設定一次。'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('username-field')), 'new_name');
    await tester.tap(find.byKey(const ValueKey('username-save')));
    await tester.pumpAndSettle();
    expect(sent.single, {'username': 'new_name'});
    // Saved: from now on its changes are the account center's.
    expect(field().readOnly, isTrue);
    expect(find.byKey(const ValueKey('username-save')), findsNothing);
    // The account center is named and linked once on the page, for both.
    expect(find.text('姓名和使用者名稱請至 CycleUni 帳號中心修改。', skipOffstage: false), findsOneWidget);
    expect(find.text('開啟帳號中心', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('帳號中心', skipOffstage: false), findsNWidgets(2));
  });

  testWidgets('username: one that exists is read-only, no save button', (tester) async {
    final me = {...meJson(role: 'student', name: '林同學'), 'username': 'has_one'};
    await bootApp(
      tester,
      await signedInApi({}, me: me),
      location: '/me/profile',
      config: uniauth,
    );
    await tester.scrollUntilVisible(find.byKey(const ValueKey('username-field')), 200, scrollable: find.byType(Scrollable).first);
    final field = tester.widget<TextField>(
      find.descendant(of: find.byKey(const ValueKey('username-field')), matching: find.byType(TextField)),
    );
    expect(field.readOnly, isTrue);
    expect(find.byKey(const ValueKey('username-save')), findsNothing);
    // The account center is named and linked once on the page, for both.
    expect(find.text('姓名和使用者名稱請至 CycleUni 帳號中心修改。', skipOffstage: false), findsOneWidget);
    expect(find.text('開啟帳號中心', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('帳號中心', skipOffstage: false), findsNWidgets(2));
  });

  testWidgets('security settings with local accounts: no identity linking, no account center', (tester) async {
    final api = await signedInApi({});
    await bootApp(tester, api, location: '/me/security');
    expect(find.byKey(const ValueKey('sign-in-methods')), findsNothing);
    expect(find.byKey(const ValueKey('account-center')), findsNothing);
    expect(find.byKey(const ValueKey('passkeys')), findsNothing);
    expect(find.byKey(const ValueKey('logout-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('delete-account')), findsOneWidget);
  });
}
