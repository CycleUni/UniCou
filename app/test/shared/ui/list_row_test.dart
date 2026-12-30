import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/paper/rule_divider.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/pump.dart';

Widget _page(List<Widget> children) => UPage(
  title: const Text('x'),
  body: ListView(children: children),
);

void main() {
  testWidgets('the facts under a title go on to the next line at a dot, and are read and found as one text', (tester) async {
    Widget row(double width, String facts) => _page([
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: UListRow(title: const Text('row'), subtitle: Text(facts), trailing: const Text('12'), onTap: () {}),
        ),
      ),
    ]);
    const facts = '單題 · 已結束 · 匿名';
    double top(String part) => tester.getTopLeft(find.textContaining(part, findRichText: true).last).dy;
    double height(String part) => tester.getSize(find.textContaining(part, findRichText: true).last).height;

    await pumpApp(tester, row(360, facts));
    expect(find.text(facts), findsOneWidget);
    expect(top('匿名'), top('單題'));
    final line = height('單題');

    // The end of the row leaves the facts the whole width of a narrow row.
    await pumpApp(tester, row(240, facts));
    expect(top('匿名'), top('單題'));
    expect(tester.getRect(find.text('12')).bottom, lessThanOrEqualTo(top('單題')));

    await pumpApp(tester, row(110, facts));
    expect(top('匿名'), greaterThan(top('單題')));
    for (final part in ['單題', '已結束', '匿名']) {
      expect(height(part), line, reason: part);
    }
    expect(tester.getSemantics(find.text(facts)).label, contains(facts));
  });

  testWidgets('each row draws the line under it, the first one also the line above; no card', (tester) async {
    await pumpApp(tester, _page([for (var i = 0; i < 3; i++) UListRow(first: i == 0, title: Text('row $i'))]));
    expect(find.descendant(of: find.byType(UListRow), matching: find.byType(RuleDivider)), findsNWidgets(4));
    expect(find.byType(UObjectCard), findsNothing);
    // No gap: a row ends where the next one starts.
    expect(tester.getBottomLeft(find.byType(UListRow).at(0)).dy, tester.getTopLeft(find.byType(UListRow).at(1)).dy);
  });

  testWidgets('a narrow row: a button with words goes under the facts, the title keeps the whole width', (tester) async {
    await pumpApp(
      tester,
      _page([
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 248,
            child: UListRow(
              title: const Text('Safe Exam Browser'),
              subtitle: const Text('考卷 · 3 題'),
              trailing: UButton.secondary(key: const ValueKey('try'), onPressed: () {}, label: const Text('Try it')),
            ),
          ),
        ),
      ]),
    );
    expect(tester.getTopLeft(find.byKey(const ValueKey('try'))).dy, greaterThan(tester.getBottomLeft(find.text('考卷 · 3 題')).dy));
  });

  testWidgets('facts on lines of their own keep their lines, none is lost', (tester) async {
    const facts = 'one\nfile.pdf · 193 B\n9 / 10 · good';
    await pumpApp(tester, _page([const UListRow(title: Text('row'), threeLine: true, subtitle: Text(facts))]));
    expect(find.text(facts), findsOneWidget);
    expect(tester.getSize(find.text(facts)).height, greaterThan(tester.getSize(find.text('row')).height * 2));
  });

  testWidgets('a tap and a long press reach the row, and its target is tall enough', (tester) async {
    final seen = <String>[];
    await pumpApp(tester, _page([UListRow(title: const Text('row'), onTap: () => seen.add('tap'), onLongPress: () => seen.add('long'))]));
    expect(tester.getSize(find.byType(UListRow)).height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('row'));
    await tester.longPress(find.text('row'));
    expect(seen, ['tap', 'long']);
  });

  testWidgets('a pending or disabled row takes no taps; the pending one says what it waits for', (tester) async {
    var taps = 0;
    await pumpApp(
      tester,
      _page([
        UListRow(title: const Text('waiting'), pendingLabel: 'settling', trailing: const Text('end'), onTap: () => taps++),
        UListRow(title: const Text('off'), enabled: false, onTap: () => taps++),
      ]),
      settle: false,
    );
    expect(find.text('settling'), findsOneWidget);
    expect(find.text('end'), findsNothing);
    await tester.tap(find.text('waiting'));
    await tester.tap(find.text('off'));
    expect(taps, 0);
  });

  testWidgets('a selected row says so to a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, _page([UListRow(title: const Text('row'), selected: true, onTap: () {})]));
    expect(tester.getSemantics(find.text('row')), isSemantics(isSelected: true, hasTapAction: true, label: 'row'));
    handle.dispose();
  });
}
