import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/shared/account_center/account_center.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/welcome/welcome_scene.dart';
import 'package:unicou_app/shared/widgets/language_menu.dart';

import '../../helpers/fake_api.dart';
import '../../layout/layout_matrix.dart' show loadLayoutFonts;

/// SDD §22.113: the sign-in page introduces UniCou, with the welcome scene over or beside the ways to sign in.

Finder _key(String k) => find.byKey(ValueKey(k));
final _scene = find.byType(WelcomeScene);

/// What the deployed App shows: three buttons that lead to CycleUni's page, and "register".
const _shared = AppConfig(
  googleClientId: 'g',
  appleEnabled: true,
  googleEnabled: true,
  accountCenterUrl: 'https://cycleuni.com/account/',
  registerUrl: 'https://cycleuni.com/account/register',
);

Future<FakeApi> _open(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  AppConfig config = _shared,
  LanguagePref language = LanguagePref.zhTw,
  List<Object> schools = const [],
}) async {
  final api = FakeApi({
    'GET /status': (o) async => json({'status': 'ok', 'notice': null, 'sso_schools': schools}),
  })..language = language;
  await bootApp(
    tester,
    api,
    location: '/login',
    size: size,
    config: config,
    extra: [
      accountCenterPromptProvider.overrideWithValue((_) => null),
      accountCenterRedirectProvider.overrideWithValue(config.accountCenterUrl.isNotEmpty),
    ],
  );
  return api;
}

void main() {
  for (final (name, size) in [('a phone', Size(390, 844)), ('a short phone', Size(375, 667)), ('a tablet', Size(820, 1180))]) {
    testWidgets('$name: the scene above, not read out; every way to sign in without scrolling', (tester) async {
      await tester.runAsync(loadLayoutFonts);
      final handle = tester.ensureSemantics();
      await _open(tester, size: size);
      expect(find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == '歡迎使用 UniCou'), findsOneWidget);
      expect(find.text('簽到成功'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('簽到成功')), findsNothing);
      expect(tester.getRect(_scene).bottom, lessThan(tester.getRect(_key('login-title')).top));
      expect(_key('brand-logo'), findsNothing);
      expect(tester.getRect(_key('google-button')).height, tester.getRect(_key('apple-button')).height);
      expect(tester.getRect(_key('go-register')).bottom, size.height - 24, reason: 'at the bottom, in reach of a thumb');
      handle.dispose();
    });
  }

  testWidgets('a wide window: the scene beside the buttons', (tester) async {
    await _open(tester, size: const Size(1440, 900));
    expect(tester.getRect(_scene).right, lessThan(tester.getRect(_key('login-title')).left));
    expect(tester.getRect(_key('go-register')).bottom, lessThan(900));
  });

  testWidgets('a small screen, or large text: the logo instead of the scene', (tester) async {
    await _open(tester, size: const Size(320, 568));
    expect(_scene, findsNothing);
    expect(_key('brand-logo'), findsOneWidget);
    tester.view.physicalSize = const Size(390, 844) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    expect(_scene, findsOneWidget);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(_scene, findsNothing);
  });

  testWidgets('the keyboard and a turned device keep the page, the field and what was typed', (tester) async {
    await _open(tester, config: testConfig);
    await tester.ensureVisible(_key('login-email'));
    await tester.pumpAndSettle();
    await tester.showKeyboard(_key('login-email'));
    await tester.enterText(_key('login-email'), 't@example.edu');
    final scene = tester.getSize(_scene);
    final state = tester.state(find.descendant(of: _key('login-email'), matching: find.byType(EditableText)));
    tester.view.viewInsets = FakeViewPadding(bottom: 336 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.getSize(_scene), scene);
    expect(tester.testTextInput.isVisible, isTrue);

    tester.view.physicalSize = const Size(844, 390) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    expect(tester.state(find.descendant(of: _key('login-email'), matching: find.byType(EditableText))), same(state));
    expect(find.text('t@example.edu'), findsOneWidget);
  });

  testWidgets('a refused sign-in is said between the title and the buttons, and the buttons stay where they are', (tester) async {
    final api = await _open(tester, config: testConfig);
    api.routes['POST /auth/login'] = (o) async => FakeResponse.error(401, 'auth.errInvalidCredentials');
    final field = tester.getRect(_key('login-email'));
    await tester.enterText(_key('login-email'), 't@example.edu');
    await tester.enterText(_key('login-password'), 'password123');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    final banner = tester.getRect(find.byType(UNotice).first);
    expect(banner.top, greaterThan(tester.getRect(_key('login-title')).bottom));
    expect(banner.bottom, lessThan(tester.getRect(_key('login-email')).top));
    expect(tester.getRect(_key('login-email')), field);
  });

  for (final language in [LanguagePref.zhTw, LanguagePref.en]) {
    for (final size in const [Size(320, 568), Size(390, 844), Size(844, 390), Size(700, 690), Size(820, 1180), Size(1440, 900)]) {
      testWidgets('${language.name}, ${size.width}×${size.height}: fits with many schools, also at twice the text size', (tester) async {
        await tester.runAsync(loadLayoutFonts);
        final handle = tester.ensureSemantics();
        await _open(
          tester,
          size: size,
          language: language,
          config: const AppConfig(passwordSignIn: true, registerUrl: 'https://cycleuni.com/account/register'),
          schools: [
            for (var i = 0; i < 8; i++) {'id': 's$i', 'name': '國立很長名字的科技大學 $i', 'button_label': null},
          ],
        );
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final scale in [1.0, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await tester.pumpAndSettle();
          expect(find.byType(LanguageMenuButton).hitTestable(), findsOneWidget);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await tester.ensureVisible(_key('go-register'));
          await tester.pumpAndSettle();
          expect(_key('school-sso-s7'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.byType(LanguageMenuButton));
        }
        handle.dispose();
      });
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name}: readable', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final handle = tester.ensureSemantics();
      await _open(tester);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      handle.dispose();
    });
  }
}
