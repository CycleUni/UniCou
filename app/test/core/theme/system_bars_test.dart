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
        builder: (_, child) => ClearSystemNavigation(child: child!),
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
}
