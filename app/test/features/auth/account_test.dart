import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';

import '../../helpers/fake_api.dart';

/// The account page is a long list (settings above the password form): bring [f] on screen first.
Future<void> scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('change password posts both fields and keeps the user signed in', (tester) async {
    final api = await signedInApi({
      'POST /auth/password/change': (o) async {
        expect(bodyOf(o), {'current_password': 'oldpassword', 'new_password': 'newpassword1'});
        return json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()});
      },
    });
    final c = await bootApp(tester, api, location: '/me');
    await scrollTo(tester, find.byKey(const ValueKey('current-password')));
    await tester.enterText(find.byKey(const ValueKey('current-password')), 'oldpassword');
    await tester.enterText(find.byKey(const ValueKey('new-password')), 'newpassword1');
    await scrollTo(tester, find.widgetWithText(FilledButton, '變更密碼'));
    await tester.tap(find.widgetWithText(FilledButton, '變更密碼'));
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
    final c = await bootApp(tester, api, location: '/me');
    await scrollTo(tester, find.byKey(const ValueKey('current-password')));
    await tester.enterText(find.byKey(const ValueKey('current-password')), 'oldpassword');
    await tester.enterText(find.byKey(const ValueKey('new-password')), 'newpassword1');
    await scrollTo(tester, find.widgetWithText(FilledButton, '變更密碼'));
    await tester.tap(find.widgetWithText(FilledButton, '變更密碼'));
    await tester.pumpAndSettle();
    expect(find.text('為了安全，請重新登入後再操作'), findsOneWidget);
    await scrollTo(tester, find.text('重新登入'));
    await tester.tap(find.text('重新登入'));
    await tester.pumpAndSettle();
    expect(c.read(authStateProvider), isA<SignedOut>());
    expect(currentPath(c), startsWith('/login'));
  });

  testWidgets('student switches to a teacher account in settings after confirming', (tester) async {
    var calls = 0;
    final api = await signedInApi({
      'POST /me/become-teacher': (o) async {
        calls++;
        return json(meJson(role: 'teacher', name: '林同學'));
      },
    }, me: meJson(role: 'student', name: '林同學', teacherStatus: 'none'));
    final c = await bootApp(tester, api, location: '/me');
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
    await bootApp(tester, api, location: '/me');
    expect(find.byKey(const ValueKey('become-teacher')), findsNothing);
  });

  testWidgets('pending teacher application is visible; logout returns to login with a notice', (tester) async {
    final api = await signedInApi({
      'POST /auth/logout': (o) async => const FakeResponse(204),
    }, me: meJson(role: 'student', teacherStatus: 'pending'));
    final c = await bootApp(tester, api, location: '/me');
    expect(find.byKey(const ValueKey('teacher-pending')), findsOneWidget);
    await scrollTo(tester, find.byKey(const ValueKey('logout')));
    await tester.tap(find.byKey(const ValueKey('logout')));
    await tester.pumpAndSettle();
    expect(currentPath(c), startsWith('/login'));
    expect(find.text('已登出'), findsOneWidget);
  });
}
