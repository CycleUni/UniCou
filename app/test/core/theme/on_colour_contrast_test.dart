import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/core/theme/tokens.dart';
import 'package:unicou_app/shared/ui/button.dart';
import 'package:unicou_app/shared/ui/surfaces.dart';

double _lum(Color c) {
  double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

/// WCAG 2.x contrast ratio.
double contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

final _themes = {'light': AppTheme.light(), 'dark': AppTheme.dark(), 'class time': AppTheme.classTime(), 'projector': AppTheme.projector()};
final _palettes = {'light': AppTokens.light, 'dark': AppTokens.dark, 'class time': AppTokens.classTime, 'projector': AppTokens.projector};

Future<void> _pump(WidgetTester tester, ThemeData theme, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: theme,
    home: Material(child: Center(child: child)),
  ),
);

Color _ground(WidgetTester tester, Finder of) =>
    (tester.widget<DecoratedBox>(find.descendant(of: of, matching: find.byType(DecoratedBox)).first).decoration as BoxDecoration).color!;

void main() {
  for (final MapEntry(key: name, value: theme) in _themes.entries) {
    testWidgets('$name: danger button text clears AA (4.5:1), idle and pressed', (tester) async {
      await _pump(tester, theme, UButton.danger(onPressed: () {}, label: const Text('刪除')));
      final button = find.byType(UButton);
      Color label() =>
          tester.widget<DefaultTextStyle>(find.ancestor(of: find.text('刪除'), matching: find.byType(DefaultTextStyle)).first).style.color!;
      expect(contrast(label(), _ground(tester, button)), greaterThanOrEqualTo(4.5), reason: 'idle');

      final gesture = await tester.startGesture(tester.getCenter(button));
      await tester.pump();
      expect(contrast(label(), _ground(tester, button)), greaterThanOrEqualTo(4.5), reason: 'pressed');
      await gesture.up();
    });

    testWidgets('$name: the count badge clears AA (4.5:1) and is at least 11 px', (tester) async {
      await _pump(tester, theme, const UBadge(count: 3, child: SizedBox(width: 24, height: 24)));
      final digit = tester.widget<Text>(find.text('3'));
      final ground =
          (tester.widget<Container>(find.ancestor(of: find.text('3'), matching: find.byType(Container)).first).decoration! as BoxDecoration)
              .color!;
      expect(contrast(digit.style!.color!, ground), greaterThanOrEqualTo(4.5));
      expect(digit.style!.fontSize, greaterThanOrEqualTo(11));
    });

    test('$name: captions (muted) stay AA on the selected-row and in-progress grounds', () {
      final p = _palettes[name]!;
      expect(contrast(p.muted, p.accentSoft), greaterThanOrEqualTo(4.5), reason: 'muted on accentSoft (selected row)');
      expect(contrast(p.muted, p.brickSoft), greaterThanOrEqualTo(4.5), reason: 'muted on brickSoft (in progress)');
    });

    test('$name: selected text stays readable (4.5:1) and the selection shows on paper and card', () {
      final p = _palettes[name]!;
      final selection = theme.textSelectionTheme.selectionColor;
      expect(selection, isNotNull);
      for (final ground in [p.paper, p.card]) {
        final painted = Color.alphaBlend(selection!, ground);
        expect(contrast(p.ink, painted), greaterThanOrEqualTo(4.5), reason: 'ink on the selection');
        expect(contrast(painted, ground), greaterThanOrEqualTo(1.5), reason: 'selection against the ground');
      }
    });
  }
}
