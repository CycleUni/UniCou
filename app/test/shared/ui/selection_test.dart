import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

Widget _app(Widget child) => MaterialApp(
  theme: AppTheme.light(),
  home: Scaffold(body: child),
);

void main() {
  tearDown(() => debugSelectionMenuOnWeb = false);

  Widget page() => _app(UPageSelection(child: ListView(children: [for (var i = 0; i < 60; i++) Text('第 $i 行文字')])));

  testWidgets('phones: a finger that rests before it scrolls scrolls the page and selects nothing', (tester) async {
    await tester.pumpWidget(page());
    expect(find.byType(SelectableRegion), findsNothing);
    final finger = await tester.startGesture(tester.getCenter(find.text('第 5 行文字')));
    await tester.pump(const Duration(milliseconds: 700));
    for (var i = 0; i < 6; i++) {
      await finger.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels, greaterThan(50));
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  });

  testWidgets('computers: text is selected with the mouse', (tester) async {
    await tester.pumpWidget(page());
    expect(find.byType(SelectableRegion), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux}));

  testWidgets('a browser: every word of the menu names the font that has Chinese', (tester) async {
    debugSelectionMenuOnWeb = true;
    await tester.pumpWidget(_app(const Center(child: USelectableText('研究室 412'))));
    await tester.longPress(find.text('研究室 412'));
    await tester.pumpAndSettle();
    final words = find.descendant(of: find.byType(AdaptiveTextSelectionToolbar), matching: find.byType(RichText));
    expect(words, findsWidgets);
    final body = AppTheme.light().textTheme.bodyMedium!;
    for (final p in tester.renderObjectList<RenderParagraph>(words)) {
      TextStyle? style;
      p.text.visitChildren((span) {
        style = span.style ?? style;
        return true;
      });
      expect(style?.fontFamily, body.fontFamily);
      expect(style?.fontFamilyFallback, body.fontFamilyFallback);
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows}));
}
