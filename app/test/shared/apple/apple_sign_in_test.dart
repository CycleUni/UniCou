import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/apple/apple_sign_in.dart';
import 'package:unicou_app/shared/ui/ui.dart';

void main() {
  test('appleDisplayName: family name first for CJK names, given name first otherwise, null when none', () {
    expect(appleDisplayName('小明', '王'), '王小明');
    expect(appleDisplayName('Ada', 'Lovelace'), 'Ada Lovelace');
    expect(appleDisplayName(' Ada ', null), 'Ada');
    expect(appleDisplayName(null, '  '), isNull);
    expect(appleDisplayName(null, null), isNull);
  });

  group('appleSignInAvailable', () {
    const on = AppConfig(turnstileSiteKey: 'k', webAuthMode: 'cookie', appleEnabled: true);
    const off = AppConfig(turnstileSiteKey: 'k', webAuthMode: 'cookie');

    test('iOS: when the server has Apple', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(appleSignInAvailable(on), isTrue);
      expect(appleSignInAvailable(off), isFalse);
    });

    test('Android: never', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(appleSignInAvailable(on), isFalse);
    });
  });

  Future<void> pump(WidgetTester tester, Widget child, {Brightness brightness = Brightness.light, bool settle = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(body: Center(child: child)),
      ),
    );
    // The theme change animates (the spinner never settles).
    settle ? await tester.pumpAndSettle() : await tester.pump(const Duration(milliseconds: 300));
  }

  Color background(WidgetTester tester) =>
      (tester
                  .widget<DecoratedBox>(find.descendant(of: find.byType(AppleSignInButton), matching: find.byType(DecoratedBox)).first)
                  .decoration
              as BoxDecoration)
          .color!;

  testWidgets('HIG: black on a light page, white on a dark one, 44 tall, Apple logo and title', (tester) async {
    var taps = 0;
    await pump(tester, AppleSignInButton(label: '透過 Apple 登入', onPressed: () => taps++));
    expect(background(tester), Colors.black);
    expect(tester.getSize(find.byType(AppleSignInButton)).height, 44);
    expect(find.text('透過 Apple 登入'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    await tester.tap(find.byType(AppleSignInButton));
    expect(taps, 1);

    await pump(
      tester,
      AppleSignInButton(label: '透過 Apple 登入', onPressed: () {}),
      brightness: Brightness.dark,
    );
    expect(background(tester), Colors.white);
  });

  testWidgets('busy: a spinner instead of the title, and taps are ignored', (tester) async {
    var taps = 0;
    await pump(tester, AppleSignInButton(label: 'Sign in with Apple', busy: true, onPressed: () => taps++), settle: false);
    expect(find.text('Sign in with Apple'), findsNothing);
    expect(find.byType(USpinner), findsOneWidget);
    await tester.tap(find.byType(AppleSignInButton));
    expect(taps, 0);
  });
}
