import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/core/theme/page_ground.dart';

void main() {
  testWidgets('the page takes the paper colour of the appearance, once per change', (tester) async {
    final painted = <String>[];
    Widget app(ThemeMode mode) => MaterialApp(
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: mode,
      builder: (_, child) => PageGround(paint: painted.add, child: child!),
      home: const SizedBox(),
    );
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await tester.pumpWidget(app(ThemeMode.system));
    expect(painted, ['#f7f5f0']);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(painted, ['#f7f5f0', '#181716'], reason: 'the system went dark');

    await tester.pumpWidget(app(ThemeMode.light));
    await tester.pumpAndSettle();
    expect(painted.last, '#f7f5f0', reason: 'pinned light while the system is dark');
    expect(painted, hasLength(3));
  });

  test("index.html's theme-color is the only one, so it is the one browsers read", () {
    final html = File('web/index.html').readAsStringSync().replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    expect(RegExp('name="theme-color"').allMatches(html), hasLength(1));
  });
}
