import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/core/theme/system_bars.dart';

void main() {
  Future<SystemUiOverlayStyle?> shown(WidgetTester tester, {required bool dark, double bottom = 48, bool appBar = true}) async {
    tester.view.padding = FakeViewPadding(top: 24 * tester.view.devicePixelRatio, bottom: bottom * tester.view.devicePixelRatio);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark() : AppTheme.light(),
        builder: (_, child) => SystemBars(child: child!),
        home: Scaffold(appBar: appBar ? AppBar(title: const Text('x')) : null),
      ),
    );
    await tester.pumpAndSettle();
    return SystemChrome.latestStyle;
  }

  testWidgets('Android: nothing behind the buttons, which follow the app theme, also below a page with an app bar', (tester) async {
    for (final appBar in [true, false]) {
      for (final (dark, buttons) in [(false, Brightness.dark), (true, Brightness.light)]) {
        final style = (await shown(tester, dark: dark, appBar: appBar))!;
        expect(style.systemNavigationBarColor, Colors.transparent);
        expect(style.systemNavigationBarContrastEnforced, isFalse);
        expect(style.systemNavigationBarIconBrightness, buttons);
      }
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a page that ends above the navigation leaves it to the system', (tester) async {
    expect((await shown(tester, dark: true, bottom: 0))?.systemNavigationBarContrastEnforced, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the clock follows the theme on a page without an app bar, also when it changes while the app is open', (tester) async {
    for (final (dark, ground, icons) in [
      (false, Brightness.light, Brightness.dark),
      (true, Brightness.dark, Brightness.light),
      (false, Brightness.light, Brightness.dark),
    ]) {
      for (final bottom in [48.0, 0.0]) {
        final style = (await shown(tester, dark: dark, bottom: bottom, appBar: false))!;
        expect(style.statusBarBrightness, ground);
        expect(style.statusBarIconBrightness, icons);
      }
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
}
