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
    expect(find.byKey(const ValueKey('fake-google')), findsOneWidget);
    expect(find.byKey(const ValueKey('login-email')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('sso-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('login-email')), findsOneWidget);
    expect(find.text('校園 SSO 登入'), findsOneWidget);
    for (final gone in ['還沒有帳號？註冊', '忘記密碼？', '啟用連結已過期？重寄啟用信']) {
      expect(find.text(gone), findsNothing);
    }
  });

  testWidgets('merging another school account: the offer is confirmed, then POST /me/merge', (tester) async {
    String? merged;
    final api = await signedInApi({
      'GET /me/identities': (o) async => json({'identities': <Object>[], 'has_password': false}),
      'POST /me/identities/sso': (o) async => FakeResponse.error(
        409,
        'auth.errIdentityTaken',
        extra: {
          'merge_token': 'merge-token-0123456789',
          'other': {'display_name': '舊帳號', 'email': 'old@example.edu', 'course_count': 2},
        },
      ),
      'POST /me/merge': (o) async {
        merged = bodyOf(o)['merge_token'] as String?;
        return json({'moved_courses': 2});
      },
    });
    await bootApp(tester, api, location: '/me/security');
    expect(find.byKey(const ValueKey('sign-in-methods')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bind-sso')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('merge-email')), 'old@example.edu');
    await tester.enterText(find.byKey(const ValueKey('merge-password')), 'secret-password');
    await tester.tap(find.byKey(const ValueKey('merge-continue')));
    await tester.pumpAndSettle();
    expect(find.textContaining('舊帳號'), findsOneWidget);
    expect(find.textContaining('2 門課程'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(merged, 'merge-token-0123456789');
    expect(find.text('已合併，移入 2 門課程'), findsOneWidget);
  });

  testWidgets('delete account: typing 刪除 enables it, then DELETE /me and back to sign-in', (tester) async {
    var deleted = false;
    final api = await signedInApi({
      'GET /me/identities': (o) async => json({'identities': <Object>[], 'has_password': true}),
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

  testWidgets('Apple is listed only once linked, and then only to unbind it', (tester) async {
    var linked = true;
    final api = await signedInApi({
      'GET /me/identities': (o) async => json({
        'identities': [
          if (linked) {'provider': 'apple', 'email': 'me@icloud.com'},
        ],
        'has_password': true,
      }),
      'DELETE /me/identities/apple': (o) async {
        linked = false;
        return const FakeResponse(204);
      },
    });
    await bootApp(tester, api, location: '/me/security');
    expect(find.byKey(const ValueKey('method-apple')), findsOneWidget);
    expect(find.text('me@icloud.com'), findsOneWidget);
    expect(find.text('即將推出'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('unbind-apple')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/me/identities/apple'), hasLength(1));
    expect(find.byKey(const ValueKey('method-apple')), findsNothing);
  });

  testWidgets('Google not linked and not enabled in this build: a disabled 綁定 and a note why', (tester) async {
    final api = await signedInApi({
      'GET /me/identities': (o) async => json({'identities': <Object>[], 'has_password': true}),
    });
    await bootApp(tester, api, location: '/me/security');
    final bind = find.byKey(const ValueKey('bind-google'));
    expect(tester.widget<UButton>(bind).onPressed, isNull);
    expect(find.text('此版本未啟用 Google 登入'), findsOneWidget);
  });

  testWidgets('Google enabled: 綁定 in the row posts the credential; once linked the row offers 解除綁定', (tester) async {
    String? credential;
    var linked = false;
    final api = await signedInApi({
      'GET /me/identities': (o) async => json({
        'identities': [
          if (linked) {'provider': 'google', 'email': 'me@gmail.com'},
        ],
        'has_password': true,
      }),
      'POST /me/identities/google': (o) async {
        credential = bodyOf(o)['credential'] as String?;
        linked = true;
        return const FakeResponse(204);
      },
    });
    await bootApp(
      tester,
      api,
      location: '/me/security',
      config: const AppConfig(turnstileSiteKey: 'test-key', webAuthMode: 'cookie', googleClientId: 'cid.apps.googleusercontent.com'),
    );
    expect(find.text('尚未綁定'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bind-google')));
    await tester.pumpAndSettle();
    expect(credential, 'google-id-token');
    expect(find.text('me@gmail.com'), findsOneWidget);
    expect(find.byKey(const ValueKey('unbind-google')), findsOneWidget);
    expect(find.byKey(const ValueKey('bind-google')), findsNothing);
  });

  group('Apple', () {
    const withApple = AppConfig(turnstileSiteKey: 'test-key', webAuthMode: 'cookie', appleEnabled: true);

    testWidgets('iOS: 綁定 posts the identity token and nonce (no name); once linked the row offers 解除綁定', (tester) async {
      Map<String, dynamic>? body;
      var linked = false;
      final api = await signedInApi({
        'GET /me/identities': (o) async => json({
          'identities': [
            if (linked) {'provider': 'apple', 'email': 'x@privaterelay.appleid.com'},
          ],
          'has_password': true,
        }),
        'POST /me/identities/apple': (o) async {
          body = bodyOf(o);
          linked = true;
          return const FakeResponse(204);
        },
      });
      await bootApp(tester, api, location: '/me/security', config: withApple);
      expect(find.byKey(const ValueKey('method-apple')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bind-apple')));
      await tester.pumpAndSettle();
      expect(body, {'credential': 'apple-id-token', 'nonce': 'apple-raw-nonce'});
      expect(find.text('x@privaterelay.appleid.com'), findsOneWidget);
      expect(find.byKey(const ValueKey('unbind-apple')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('an Apple identity taken by another account offers the merge', (tester) async {
      final api = await signedInApi({
        'GET /me/identities': (o) async => json({'identities': <Object>[], 'has_password': true}),
        'POST /me/identities/apple': (o) async => FakeResponse.error(
          409,
          'auth.errIdentityTaken',
          extra: {
            'merge_token': 'merge-token-apple-0123',
            'other': {'display_name': '蘋果帳號', 'email': 'a@privaterelay.appleid.com', 'course_count': 1},
          },
        ),
      });
      await bootApp(tester, api, location: '/me/security', config: withApple);
      await tester.tap(find.byKey(const ValueKey('bind-apple')));
      await tester.pumpAndSettle();
      expect(find.textContaining('蘋果帳號'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Android: no row to link Apple, but a linked Apple identity can still be unbound', (tester) async {
      var linked = true;
      final api = await signedInApi({
        'GET /me/identities': (o) async => json({
          'identities': [
            if (linked) {'provider': 'apple', 'email': 'x@privaterelay.appleid.com'},
          ],
          'has_password': true,
        }),
        'DELETE /me/identities/apple': (o) async {
          linked = false;
          return const FakeResponse(204);
        },
      });
      await bootApp(tester, api, location: '/me/security', config: withApple);
      await tester.tap(find.byKey(const ValueKey('unbind-apple')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(api.calls('DELETE', '/me/identities/apple'), hasLength(1));
      expect(find.byKey(const ValueKey('method-apple')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });
}
