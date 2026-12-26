import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/l10n/locale_sync.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

Future<FakeResponse> Function(RequestOptions) patchMe(Map<String, dynamic> me) =>
    (o) async => json(me..addAll(bodyOf(o)));

void main() {
  testWidgets('changing the language while signed in saves it to the account', (tester) async {
    final me = meJson();
    final api = await signedInApi({'PATCH /me': patchMe(me)}, me: me);
    final c = await bootApp(tester, api, location: '/me');
    expect(api.calls('PATCH', '/me'), isEmpty);
    // Account › preferences › language (showing the current one) opens the choices on a page of their own.
    expect(find.descendant(of: find.byKey(const ValueKey('account-language')), matching: find.text('繁體中文')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('account-language')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('account-language')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('language-menu')), findsNothing, reason: 'one globe, no popup button');
    await tester.tap(find.byKey(const ValueKey('language-en')));
    await tester.pumpAndSettle();
    expect(bodyOf(api.calls('PATCH', '/me').single), {'locale': 'en'});
    expect(c.read(languageProvider), LanguagePref.en);
    expect(find.descendant(of: find.byType(UTopBar), matching: find.text('Language')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('language-en')), matching: find.byIcon(AppIcons.check)), findsOneWidget);
    expect(api.languageStore.value, LanguagePref.en);
  });

  testWidgets('following the device: the account language applies after sign-in', (tester) async {
    final api = await signedInApi({}, me: {...meJson(), 'locale': 'en'})
      ..language = LanguagePref.system;
    final c = await bootApp(
      tester,
      api,
      location: '/me',
      extra: [
        deviceLocalesProvider.overrideWithValue(const [Locale('zh', 'TW')]),
      ],
    );
    expect(c.read(languageProvider), LanguagePref.en);
    expect(find.descendant(of: find.byType(UTopBar), matching: find.text('Account')), findsOneWidget);
    expect(api.calls('PATCH', '/me'), isEmpty);
  });

  testWidgets('following the device in the same language as the account: nothing changes', (tester) async {
    final api = await signedInApi({}, me: {...meJson(), 'locale': 'en'})
      ..language = LanguagePref.system;
    final c = await bootApp(
      tester,
      api,
      location: '/me',
      extra: [
        deviceLocalesProvider.overrideWithValue(const [Locale('en', 'US')]),
      ],
    );
    expect(c.read(languageProvider), LanguagePref.system);
    expect(api.calls('PATCH', '/me'), isEmpty);
  });

  testWidgets('a language chosen on the sign-in screen is kept and saved to the account', (tester) async {
    final me = meJson();
    final api = FakeApi({
      'POST /auth/login': (o) async => json({'access_token': 'at', 'refresh_token': 'rt', 'user': me}),
      'GET /courses': (o) async => json({'results': <Object>[]}),
      'PATCH /me': patchMe(me),
    })..language = LanguagePref.system;
    final c = await bootApp(
      tester,
      api,
      extra: [
        deviceLocalesProvider.overrideWithValue(const [Locale('zh', 'TW')]),
      ],
    );
    expect(currentPath(c), startsWith('/login'));
    await tester.tap(find.byKey(const ValueKey('language-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('language-en')));
    await tester.pumpAndSettle();
    // Signed out: nothing to save yet.
    expect(api.calls('PATCH', '/me'), isEmpty);
    await tester.enterText(find.byKey(const ValueKey('login-email')), 'u1@example.edu');
    await tester.enterText(find.byKey(const ValueKey('login-password')), 'password123');
    await tester.tap(find.widgetWithText(UButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/home');
    expect(c.read(languageProvider), LanguagePref.en);
    expect(bodyOf(api.calls('PATCH', '/me').single), {'locale': 'en'});
  });

  testWidgets('a failed language save stays local and silent', (tester) async {
    final api = await signedInApi({'PATCH /me': (o) async => FakeResponse.error(500, 'common.errInternal')});
    final c = await bootApp(tester, api, location: '/me/language');
    await tester.tap(find.byKey(const ValueKey('language-en')));
    await tester.pumpAndSettle();
    expect(c.read(languageProvider), LanguagePref.en);
    expect(find.byType(UToast), findsNothing);
  });

  group('phone App: the system setting decides, never the account', () {
    void phone(WidgetTester tester, Locale system) {
      systemLanguageOnly = true;
      tester.platformDispatcher.localesTestValue = [system];
      addTearDown(() {
        systemLanguageOnly = false;
        tester.platformDispatcher.clearLocalesTestValue();
      });
    }

    Finder title(String text) => find.descendant(of: find.byType(UTopBar), matching: find.text(text));

    testWidgets('another account language is not taken over; the account gets the phone\'s', (tester) async {
      phone(tester, const Locale('en', 'US'));
      final me = {...meJson(), 'locale': 'zh-TW'};
      final api = await signedInApi({'PATCH /me': patchMe(me)}, me: me)
        ..language = LanguagePref.system;
      final c = await bootApp(tester, api, location: '/me');
      expect(title('Account'), findsOneWidget);
      expect(c.read(languageProvider), LanguagePref.system);
      expect(api.languageStore.value, LanguagePref.system);
      expect(bodyOf(api.calls('PATCH', '/me').single), {'locale': 'en'});
    });

    testWidgets('the same language as the account: nothing is saved', (tester) async {
      phone(tester, const Locale('en', 'US'));
      final api = await signedInApi({}, me: {...meJson(), 'locale': 'en'})
        ..language = LanguagePref.system;
      await bootApp(tester, api, location: '/me');
      expect(title('Account'), findsOneWidget);
      expect(api.calls('PATCH', '/me'), isEmpty);
    });

    testWidgets('a new system language while signed in applies at once and is saved to the account', (tester) async {
      phone(tester, const Locale('zh', 'TW'));
      final me = {...meJson(), 'locale': 'zh-TW'};
      final api = await signedInApi({'PATCH /me': patchMe(me)}, me: me)
        ..language = LanguagePref.system;
      final c = await bootApp(tester, api, location: '/me');
      expect(title('Account'), findsNothing);
      expect(api.calls('PATCH', '/me'), isEmpty);
      tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
      await tester.pumpAndSettle();
      expect(title('Account'), findsOneWidget);
      expect(bodyOf(api.calls('PATCH', '/me').single), {'locale': 'en'});
      // And back again: the observer outlives a change.
      tester.platformDispatcher.localesTestValue = const [Locale('zh', 'TW')];
      await tester.pumpAndSettle();
      expect(title('Account'), findsNothing);
      expect(bodyOf(api.calls('PATCH', '/me').last), {'locale': 'zh-TW'});
      expect(api.calls('PATCH', '/me'), hasLength(2));
      expect(c.read(languageProvider), LanguagePref.system);
    });

    testWidgets('a new system language while signed out: nothing to save', (tester) async {
      phone(tester, const Locale('zh', 'TW'));
      final api = FakeApi({})..language = LanguagePref.system;
      await bootApp(tester, api, location: '/login');
      tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
      await tester.pumpAndSettle();
      expect(find.widgetWithText(UButton, 'Sign in'), findsOneWidget);
      expect(api.calls('PATCH', '/me'), isEmpty);
    });
  });

  testWidgets('web: a new browser language is not saved to the account', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'TW')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final api = await signedInApi({}, me: {...meJson(), 'locale': 'zh-TW'})
      ..language = LanguagePref.system;
    await bootApp(tester, api, location: '/me');
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
    await tester.pumpAndSettle();
    expect(api.calls('PATCH', '/me'), isEmpty);
  });
}
