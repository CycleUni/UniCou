import 'package:flutter/services.dart';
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

/// A field before, the menu button, a select and a field after it, as Tab meets them.
class _Page extends StatefulWidget {
  const _Page({required this.items, required this.picked});
  final List<UMenuItem<String>> items;
  final List<String> picked;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  String _value = 'o2';

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        UButton(key: const ValueKey('before'), onPressed: () {}, label: const Text('before')),
        UMenuButton<String>(key: const ValueKey('menu'), items: widget.items, onSelected: widget.picked.add),
        USelect<String>(
          key: const ValueKey('select'),
          value: _value,
          options: [for (var i = 1; i <= 40; i++) USelectOption('o$i', 'Option $i', enabled: i != 3)],
          onChanged: (v) => setState(() => _value = v),
        ),
        UButton(key: const ValueKey('after'), onPressed: () {}, label: const Text('after')),
      ],
    ),
  );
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

  group('keyboard', () {
    const items = [
      UMenuItem(value: 'off', label: 'Archive', enabled: false),
      UMenuItem(value: 'copy', label: 'Copy'),
      UMenuItem(value: 'paste', label: 'Paste', enabled: false),
      UMenuItem(value: 'move', label: 'Move'),
      UMenuItem(value: 'cut', label: 'Cut'),
      UMenuItem(value: 'delete', label: 'Delete', destructive: true),
    ];
    late List<String> picked;

    Future<void> pump(WidgetTester tester) async {
      picked = [];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: _Page(items: items, picked: picked),
        ),
      );
    }

    /// Whether the keyboard is in the thing [f] finds.
    bool focused(Finder f) {
      final at = FocusManager.instance.primaryFocus?.context as Element?;
      final want = f.evaluate().single;
      var found = at == want;
      at?.visitAncestorElements((e) {
        found = found || e == want;
        return !found;
      });
      return found;
    }

    /// The label of the menu row the keyboard is on.
    String? row() {
      final at = FocusManager.instance.primaryFocus?.context;
      if (at == null) return null;
      final texts = find.descendant(of: find.byElementPredicate((e) => e == at), matching: find.byType(Text)).evaluate();
      return texts.length == 1 ? (texts.single.widget as Text).data : null;
    }

    Finder key(String k) => find.byKey(ValueKey(k));

    Future<void> press(WidgetTester tester, LogicalKeyboardKey k, {String? character}) async {
      await tester.sendKeyEvent(k, character: character);
      await tester.pumpAndSettle();
    }

    Future<void> tabTo(WidgetTester tester, String k) async {
      for (var i = 0; i < 6 && !(FocusManager.instance.primaryFocus?.context != null && focused(key(k))); i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      expect(focused(key(k)), isTrue);
    }

    testWidgets('Up and Down skip disabled entries and wrap, Home and End go to the ends', (tester) async {
      await pump(tester);
      await tabTo(tester, 'menu');
      await press(tester, LogicalKeyboardKey.enter);
      expect(row(), 'Copy', reason: 'nothing is chosen: the first entry that can be');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(row(), 'Move');
      await press(tester, LogicalKeyboardKey.end);
      expect(row(), 'Delete');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(row(), 'Copy');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(row(), 'Delete');
      await press(tester, LogicalKeyboardKey.home);
      expect(row(), 'Copy');
    });

    testWidgets('a letter goes to the next entry that starts with it', (tester) async {
      await pump(tester);
      await tabTo(tester, 'menu');
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.keyC, character: 'c');
      expect(row(), 'Cut');
      await press(tester, LogicalKeyboardKey.keyC, character: 'c');
      expect(row(), 'Copy');
      await press(tester, LogicalKeyboardKey.keyA, character: 'a');
      expect(row(), 'Copy', reason: 'Archive is disabled');
    });

    for (final (name, k) in [('Enter', LogicalKeyboardKey.enter), ('Space', LogicalKeyboardKey.space)]) {
      testWidgets('$name opens and chooses; the button has the focus after', (tester) async {
        await pump(tester);
        await tabTo(tester, 'menu');
        await press(tester, k);
        await press(tester, LogicalKeyboardKey.arrowDown);
        await press(tester, k);
        expect(picked, ['move']);
        expect(find.text('Move'), findsNothing);
        expect(focused(key('menu')), isTrue);
      });
    }

    testWidgets('Enter held down opens the menu and does not choose from it', (tester) async {
      await pump(tester);
      await tabTo(tester, 'menu');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(picked, isEmpty);
      expect(row(), 'Copy');
    });

    testWidgets('Esc closes and goes back to the button, also after a click', (tester) async {
      await pump(tester);
      await tabTo(tester, 'menu');
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.text('Copy'), findsNothing);
      expect(focused(key('menu')), isTrue);

      await tabTo(tester, 'before');
      await tester.tap(key('menu'));
      await tester.pumpAndSettle();
      expect(row(), isNull, reason: 'a click marks no entry');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(row(), 'Copy');
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.text('Copy'), findsNothing);
      expect(focused(key('menu')), isTrue);
      expect(picked, isEmpty);
    });

    testWidgets('Tab closes and goes on after the button, Shift+Tab before it', (tester) async {
      await pump(tester);
      await tabTo(tester, 'menu');
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.tab);
      expect(find.text('Copy'), findsNothing);
      expect(focused(key('select')), isTrue);

      await tabTo(tester, 'menu');
      await press(tester, LogicalKeyboardKey.enter);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(tester, LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(find.text('Copy'), findsNothing);
      expect(focused(key('before')), isTrue);
    });

    testWidgets('a select opens on its choice, a long list scrolls along, the choice is kept', (tester) async {
      await pump(tester);
      await tabTo(tester, 'select');
      await press(tester, LogicalKeyboardKey.space);
      expect(row(), 'Option 2');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(row(), 'Option 4');
      final list = tester.getRect(find.ancestor(of: find.text('Option 4'), matching: find.byType(SingleChildScrollView)));
      await press(tester, LogicalKeyboardKey.end);
      expect(row(), 'Option 40');
      var at = tester.getRect(find.text('Option 40'));
      expect(at.top >= list.top && at.bottom <= list.bottom, isTrue, reason: '$at in $list');
      await press(tester, LogicalKeyboardKey.home);
      at = tester.getRect(find.text('Option 1'));
      expect(at.top >= list.top && at.bottom <= list.bottom, isTrue, reason: '$at in $list');
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.text('Option 1'), findsOneWidget);
      expect(find.text('Option 40'), findsNothing);
      expect(focused(key('select')), isTrue);
    });

    testWidgets('the entries stay buttons, the choice selected, the disabled one disabled', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester);
      await tabTo(tester, 'select');
      await press(tester, LogicalKeyboardKey.enter);
      expect(
        tester.getSemantics(find.text('Option 2').last),
        isSemantics(isButton: true, isSelected: true, isFocused: true, isEnabled: true, hasTapAction: true, label: 'Option 2'),
      );
      expect(tester.getSemantics(find.text('Option 3')), isSemantics(isButton: true, isEnabled: false, label: 'Option 3'));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });
  });
}
