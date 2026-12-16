import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/theme/tokens.dart';

const _three = [
  AdaptiveDestination(icon: AppIcons.house, label: '首頁'),
  AdaptiveDestination(icon: AppIcons.users, label: '課程'),
  AdaptiveDestination(icon: AppIcons.circleUser, label: '帳號'),
];

Future<void> _pump(WidgetTester tester, Widget child, {double width = 390}) async {
  tester.view.physicalSize = Size(width, 844) * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Material(child: child),
    ),
  );
  await tester.pumpAndSettle();
}

Iterable<BoxDecoration> _decorations(WidgetTester tester, Finder of) => tester
    .widgetList<DecoratedBox>(find.descendant(of: of, matching: find.byType(DecoratedBox)))
    .map((d) => d.decoration)
    .whereType<BoxDecoration>();

void main() {
  testWidgets('phone bottom bar: flat, full width, no shadow, no pill, 12 px labels, ink-blue rule on the selected', (tester) async {
    await _pump(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: UNavBar(destinations: _three, selectedIndex: 1, onSelected: (_) {}),
      ),
    );
    final bar = find.byType(UNavBar);
    expect(tester.getSize(bar).width, 390);
    for (final d in _decorations(tester, bar)) {
      expect(d.boxShadow, anyOf(isNull, isEmpty));
      expect(d.borderRadius, isNull);
    }
    final p = AppTokens.light;
    expect(_decorations(tester, bar).first.border, Border(top: BorderSide(color: p.lineStrong)));
    final selected = _decorations(tester, find.byKey(const ValueKey('nav-課程'))).single;
    expect((selected.border! as Border).top, BorderSide(color: p.accent, width: 2));
    for (final label in ['首頁', '課程', '帳號']) {
      expect(tester.widget<Text>(find.text(label)).style!.fontSize, 12);
    }
  });

  testWidgets('course tabs strip: 48 px tall, and the selected tab scrolls into view when it changes', (tester) async {
    final tabs = [for (var i = 0; i < 9; i++) AdaptiveDestination(icon: AppIcons.house, label: '分頁$i')];
    var selected = 0;
    late StateSetter set;
    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, s) {
          set = s;
          return Align(
            alignment: Alignment.topCenter,
            child: UContents(destinations: tabs, selectedIndex: selected, onSelected: (_) {}),
          );
        },
      ),
      width: 320,
    );
    expect(tester.getSize(find.byType(UContents)).height, greaterThanOrEqualTo(48));
    final last = find.byKey(const ValueKey('nav-分頁8'));
    expect(tester.getTopLeft(last).dx, greaterThan(320)); // off screen at first

    set(() => selected = 8);
    await tester.pumpAndSettle();
    expect(tester.getRect(last).right, lessThanOrEqualTo(320));
    expect(tester.getRect(last).left, greaterThanOrEqualTo(0));
  });
}
