import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  test('device locales resolve to zh_TW or en; anything else is zh_TW', () {
    expect(resolveLocale(const [Locale('en', 'US')]), const Locale('en'));
    expect(resolveLocale(const [Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'HK')]), const Locale('zh', 'TW'));
    expect(resolveLocale(const [Locale('ja'), Locale('en', 'GB')]), const Locale('en'));
    expect(resolveLocale(const [Locale('fr')]), const Locale('zh', 'TW'));
    expect(resolveLocale(null), const Locale('zh', 'TW'));
    // A phone or desktop app: the order of the system's list is the person's own (an app language of English puts it first).
    expect(resolveLocale(const [Locale('en', 'US'), Locale('zh', 'TW')]), const Locale('en'));
  });

  test('a browser that names Chinese anywhere is Chinese: its list may start with English on a Chinese device', () {
    const en = [Locale('en', 'US'), Locale('en')];
    expect(resolveBrowserLocale(const [...en, Locale('zh', 'TW')], ui: 'en-US'), const Locale('zh', 'TW'));
    expect(resolveBrowserLocale(en, ui: 'zh-TW'), const Locale('zh', 'TW'));
    expect(resolveBrowserLocale(en, ui: 'zh'), const Locale('zh', 'TW'));
    expect(resolveBrowserLocale(en, ui: 'en-US'), const Locale('en'));
    expect(resolveBrowserLocale(en, ui: null), const Locale('en'));
    expect(resolveBrowserLocale(const [Locale('fr')], ui: 'fr'), const Locale('zh', 'TW'));
  });

  testWidgets('phone App: no language menu, and an earlier saved choice is ignored (the system setting decides)', (tester) async {
    systemLanguageOnly = true;
    addTearDown(() => systemLanguageOnly = false);
    await bootApp(tester, FakeApi({}), location: '/login');
    expect(find.byKey(const ValueKey('language-menu')), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
    expect(container.read(languageProvider), LanguagePref.system);
  });

  testWidgets('switching to English on the sign-in screen translates it and is remembered', (tester) async {
    final api = FakeApi({});
    await bootApp(tester, api, location: '/login');
    expect(find.widgetWithText(UButton, '登入'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('language-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('language-en')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(UButton, 'Sign in'), findsOneWidget);
    expect(find.text('Account sign-in'), findsOneWidget);
    expect(api.languageStore.value, LanguagePref.en);
  });

  testWidgets('"system" follows the device language (en_US in tests)', (tester) async {
    final api = FakeApi({})..language = LanguagePref.system;
    await bootApp(tester, api, location: '/login');
    expect(find.widgetWithText(UButton, 'Sign in'), findsOneWidget);
  });

  testWidgets('backend errors are translated in English too', (tester) async {
    final api = FakeApi({'POST /auth/login': (o) async => FakeResponse.error(401, 'auth.errInvalidCredentials')})
      ..language = LanguagePref.en;
    await bootApp(tester, api, location: '/login');
    await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@b.c');
    await tester.enterText(find.byKey(const ValueKey('login-password')), 'x');
    await tester.tap(find.widgetWithText(UButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Incorrect email or password'), findsOneWidget);
  });
}
