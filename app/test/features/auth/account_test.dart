import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

/// The account page is a long list (settings above the password form): bring [f] on screen first.
Future<void> scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  group('layout (grouped like UniBooks)', () {
    testWidgets('phone: profile, then 我的 / 上課 / 偏好 groups, sign out last; a section opens with a back button', (tester) async {
      final c = await bootApp(tester, await signedInApi({}), location: '/me');
      for (final t in ['我的', '上課', '偏好', '個人資料', '登入與安全', '學校', '我的節次表', '推播通知', '語言', '登出']) {
        await scrollTo(tester, find.text(t));
        expect(find.text(t), findsOneWidget, reason: t);
      }
      double y(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
      expect(y('account-profile'), lessThan(y('account-school')));
      expect(y('account-notifications'), lessThan(y('logout')));
      // Section forms are not on the menu itself.
      expect(find.byKey(const ValueKey('current-password')), findsNothing);

      await scrollTo(tester, find.byKey(const ValueKey('account-security')));
      await tester.tap(find.byKey(const ValueKey('account-security')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me/security');
      expect(find.byKey(const ValueKey('current-password')), findsOneWidget);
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
      expect(find.byType(UBackButton), findsNothing);
    });

    testWidgets('an unknown section goes to the menu', (tester) async {
      final c = await bootApp(tester, await signedInApi({}), location: '/me/nope');
      expect(currentPath(c), '/me');
    });
  });

  testWidgets('change password posts both fields and keeps the user signed in', (tester) async {
    final api = await signedInApi({
      'POST /auth/password/change': (o) async {
        expect(bodyOf(o), {'current_password': 'oldpassword', 'new_password': 'newpassword1'});
        return json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()});
      },
    });
    final c = await bootApp(tester, api, location: '/me/security');
    await scrollTo(tester, find.byKey(const ValueKey('current-password')));
    await tester.enterText(find.byKey(const ValueKey('current-password')), 'oldpassword');
    await tester.enterText(find.byKey(const ValueKey('new-password')), 'newpassword1');
    await scrollTo(tester, find.widgetWithText(UButton, '變更密碼'));
    await tester.tap(find.widgetWithText(UButton, '變更密碼'));
    await tester.pumpAndSettle();
    expect(find.text('密碼已變更'), findsOneWidget);
    expect(api.store.accessToken, 'at2');
    expect(c.read(authStateProvider), isA<SignedIn>());
  });

  testWidgets('stale sign-in: explains and offers to sign in again', (tester) async {
    final api = await signedInApi({
      'POST /auth/password/change': (o) async => FakeResponse.error(403, 'auth.errRecentSignInRequired'),
      'POST /auth/logout': (o) async => const FakeResponse(204),
    });
    final c = await bootApp(tester, api, location: '/me/security');
    await scrollTo(tester, find.byKey(const ValueKey('current-password')));
    await tester.enterText(find.byKey(const ValueKey('current-password')), 'oldpassword');
    await tester.enterText(find.byKey(const ValueKey('new-password')), 'newpassword1');
    await scrollTo(tester, find.widgetWithText(UButton, '變更密碼'));
    await tester.tap(find.widgetWithText(UButton, '變更密碼'));
    await tester.pumpAndSettle();
    expect(find.text('為了安全，請重新登入後再操作'), findsOneWidget);
    await scrollTo(tester, find.text('重新登入'));
    await tester.tap(find.text('重新登入'));
    await tester.pumpAndSettle();
    expect(c.read(authStateProvider), isA<SignedOut>());
    expect(currentPath(c), startsWith('/login'));
  });

  testWidgets('student switches to a teacher account under 個人資料 after confirming', (tester) async {
    var calls = 0;
    final api = await signedInApi({
      'POST /me/become-teacher': (o) async {
        calls++;
        return json(meJson(role: 'teacher', name: '林同學'));
      },
    }, me: meJson(role: 'student', name: '林同學'));
    final c = await bootApp(tester, api, location: '/me');
    expect(find.byKey(const ValueKey('become-teacher')), findsNothing, reason: 'not on the menu');
    c.read(routerProvider).go('/me/profile');
    await tester.pumpAndSettle();
    await scrollTo(tester, find.byKey(const ValueKey('become-teacher')));
    await tester.tap(find.byKey(const ValueKey('become-teacher')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect((c.read(authStateProvider) as SignedIn).role, GlobalRole.teacher);
    expect(find.text('已轉為教師帳號'), findsOneWidget);
    expect(find.byKey(const ValueKey('become-teacher')), findsNothing);
  });

  testWidgets('teachers do not see the switch', (tester) async {
    final api = await signedInApi({});
    await bootApp(tester, api, location: '/me/profile');
    expect(find.byKey(const ValueKey('profile-name')), findsOneWidget);
    expect(find.byKey(const ValueKey('become-teacher')), findsNothing);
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
