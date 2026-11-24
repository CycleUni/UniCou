import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';

import '../../helpers/fake_api.dart';

void main() {
  test('device locales resolve to zh_TW or en; anything else is zh_TW', () {
    expect(resolveLocale(const [Locale('en', 'US')]), const Locale('en'));
    expect(resolveLocale(const [Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'HK')]), const Locale('zh', 'TW'));
    expect(resolveLocale(const [Locale('ja'), Locale('en', 'GB')]), const Locale('en'));
    expect(resolveLocale(const [Locale('fr')]), const Locale('zh', 'TW'));
    expect(resolveLocale(null), const Locale('zh', 'TW'));
  });

  testWidgets('switching to English on the sign-in screen translates it and is remembered', (tester) async {
    final api = FakeApi({});
    await bootApp(tester, api, location: '/login');
    expect(find.widgetWithText(FilledButton, '登入'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('language-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('language-en')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    expect(find.text('No account yet? Sign up'), findsOneWidget);
    expect(api.languageStore.value, LanguagePref.en);
  });

  testWidgets('"system" follows the device language (en_US in tests)', (tester) async {
    final api = FakeApi({})..language = LanguagePref.system;
    await bootApp(tester, api, location: '/login');
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
  });

  testWidgets('backend errors are translated in English too', (tester) async {
    final api = FakeApi({'POST /auth/login': (o) async => FakeResponse.error(401, 'auth.errInvalidCredentials')})
      ..language = LanguagePref.en;
    await bootApp(tester, api, location: '/login');
    await tester.enterText(find.byKey(const ValueKey('login-email')), 'a@b.c');
    await tester.enterText(find.byKey(const ValueKey('login-password')), 'x');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Incorrect email or password'), findsOneWidget);
    expect(find.text('Error ID: req-401'), findsOneWidget);
  });
}
