import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/shared/paper/rule_divider.dart';
import 'package:unicou_app/shared/ui/ui.dart';

Future<void> openMenu(WidgetTester tester, List<UMenuItem<String>> items) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Center(
        child: UMenuButton<String>(key: const ValueKey('menu'), items: items, onSelected: (_) {}),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('menu')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a destructive line after ordinary ones sits behind a divider', (tester) async {
    await openMenu(tester, const [
      UMenuItem(value: 'a', label: 'Copy'),
      UMenuItem(value: 'b', label: 'Reset', destructive: true),
      UMenuItem(value: 'c', label: 'Delete', destructive: true),
    ]);
    // One rule only, above the first destructive line.
    expect(find.byType(RuleDivider), findsOneWidget);
    expect(tester.getBottomLeft(find.text('Copy')).dy, lessThan(tester.getTopLeft(find.byType(RuleDivider)).dy));
    expect(tester.getTopLeft(find.byType(RuleDivider)).dy, lessThan(tester.getTopLeft(find.text('Reset')).dy));
  });

  testWidgets('a menu without destructive lines has no divider', (tester) async {
    await openMenu(tester, const [UMenuItem(value: 'a', label: 'Copy'), UMenuItem(value: 'b', label: 'Move')]);
    expect(find.byType(RuleDivider), findsNothing);
  });
}
