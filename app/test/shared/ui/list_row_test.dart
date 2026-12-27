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
  testWidgets('each row draws the line under it, the first one also the line above; no card', (tester) async {
    await pumpApp(tester, _page([for (var i = 0; i < 3; i++) UListRow(first: i == 0, title: Text('row $i'))]));
    expect(find.descendant(of: find.byType(UListRow), matching: find.byType(RuleDivider)), findsNWidgets(4));
    expect(find.byType(UObjectCard), findsNothing);
    // No gap: a row ends where the next one starts.
    expect(tester.getBottomLeft(find.byType(UListRow).at(0)).dy, tester.getTopLeft(find.byType(UListRow).at(1)).dy);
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
