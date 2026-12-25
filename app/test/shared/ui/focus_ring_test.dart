import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

/// The colors met going left from inside the button's left edge: its face, then what surrounds it, one pixel each.
Future<List<Color>> _outwards(WidgetTester tester, UButton button, ThemeData theme) async {
  FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
  const page = ValueKey('page');
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: RepaintBoundary(
        key: page,
        child: ColoredBox(
          color: theme.scaffoldBackgroundColor,
          // On whole pixels: centered, an edge could fall between two and blend.
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(padding: const EdgeInsets.all(20), child: button),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final face = tester.getRect(find.byType(UButton));
  final colors = <Color>[];
  await tester.runAsync(() async {
    final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(page)).toImage();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    for (var x = face.left.round() + 3; x > face.left.round() - 7; x--) {
      final at = (face.center.dy.round() * image.width + x) * 4;
      colors.add(Color.fromARGB(255, bytes.getUint8(at), bytes.getUint8(at + 1), bytes.getUint8(at + 2)));
    }
    image.dispose();
  });
  return colors;
}

void main() {
  for (final (name, theme) in [('light', AppTheme.light()), ('dark', AppTheme.dark())]) {
    testWidgets('the focus ring stands off a filled button ($name)', (tester) async {
      final accent = theme.extension<AppColors>()!.accent;
      final ground = theme.scaffoldBackgroundColor;
      final seen = await _outwards(tester, UButton(autofocus: true, onPressed: () {}, label: const Text('Hand in')), theme);
      // 4 of the face (3 to 0 inside), 2 of the page, 2 of the ring, then the page again.
      expect(seen.sublist(0, 4), everyElement(accent));
      expect(seen.sublist(4, 6), everyElement(ground));
      expect(seen.sublist(6, 8), everyElement(accent));
      expect(seen.sublist(8), everyElement(ground));
    });
  }
}
