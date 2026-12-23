import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  testWidgets('with Google configured: Google first, the school SSO form one tap away, no e-mail-only links', (tester) async {
    final api = FakeApi({});
    await bootApp(
      tester,
      api,
      location: '/login',
      config: const AppConfig(turnstileSiteKey: 'test-key', webAuthMode: 'cookie', googleClientId: 'cid.apps.googleusercontent.com'),
    );
    expect(find.byKey(const ValueKey('google-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('login-email')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('sso-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('login-email')), findsOneWidget);
    expect(find.text('帳號密碼登入'), findsOneWidget);
    for (final gone in ['還沒有帳號？註冊', '忘記密碼？', '啟用連結已過期？重寄啟用信']) {
      expect(find.text(gone), findsNothing);
    }
  });

  // Linked identities are managed in the UniAuth account center: UniCou's security page offers no
  // linking or unlinking, in local mode either; only its own sessions and account deletion stay.
  testWidgets('security settings: no identity linking here, sessions and deletion stay', (tester) async {
    final api = await signedInApi({});
    await bootApp(tester, api, location: '/me/security');
    expect(find.byKey(const ValueKey('sign-in-methods')), findsNothing);
    for (final gone in ['bind-google', 'unbind-google', 'bind-apple', 'unbind-apple', 'bind-sso', 'unbind-sso']) {
      expect(find.byKey(ValueKey(gone)), findsNothing, reason: gone);
    }
    expect(find.byKey(const ValueKey('account-center')), findsNothing);
    expect(find.byKey(const ValueKey('logout-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('delete-account')), findsOneWidget);
  });

  testWidgets('delete account: typing delete enables it, then DELETE /me and back to sign-in', (tester) async {
    var deleted = false;
    final api = await signedInApi({
      'DELETE /me': (o) async {
        deleted = true;
        return const FakeResponse(204);
      },
    });
    final c = await bootApp(tester, api, location: '/me/security');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('delete-account')), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const ValueKey('delete-account')));
    await tester.pumpAndSettle();
    final confirm = find.byKey(const ValueKey('delete-account-confirm'));
    expect(tester.widget<UButton>(confirm).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('delete-account-confirm-text')), '刪除');
    await tester.pump();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(deleted, isTrue);
    expect(currentPath(c), '/login');
  });
}
