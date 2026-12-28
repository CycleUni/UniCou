import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/page_column.dart';
import 'package:unicou_app/shared/widgets/stat_tiles.dart';

import '../../helpers/pump.dart';

void main() {
  const a = ValueKey('a');

  testWidgets('a small child starts at the edge of the column, not in the middle of the page', (tester) async {
    await pumpApp(
      tester,
      const UPage(
        body: Column(
          children: [
            PageColumn(
              child: Align(
                alignment: Alignment.topLeft,
                heightFactor: 1,
                child: SizedBox(key: a, width: 50, height: 20),
              ),
            ),
          ],
        ),
      ),
      size: const Size(1280, 800),
    );
    expect(tester.getTopLeft(find.byKey(a)).dx, (1280 - PageColumn.list) / 2);
    expect(tester.getSize(find.byType(PageColumn)).height, 20);
  });

  testWidgets('phone: key figures stand three to a row over the whole width', (tester) async {
    await pumpApp(
      tester,
      UPage(
        body: StatTiles(children: [for (var i = 0; i < 5; i++) SizedBox(key: ValueKey(i), height: 20)]),
      ),
    );
    expect(tester.getTopLeft(find.byKey(const ValueKey(2))).dy, tester.getTopLeft(find.byKey(const ValueKey(0))).dy);
    expect(tester.getTopRight(find.byKey(const ValueKey(2))).dx, closeTo(390, 3));
    expect(tester.getTopLeft(find.byKey(const ValueKey(3))).dy, greaterThan(20));
  });

  testWidgets('a table narrower than its frame fills it and shows no scroll bar', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await pumpApp(
      tester,
      UPage(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 901,
            child: UTable(
              columns: [for (var i = 0; i < 7; i++) UColumn(label: 'C$i')],
              rows: [
                URowData(cells: [for (var i = 0; i < 7; i++) Text('$i')]),
              ],
            ),
          ),
        ),
      ),
      size: const Size(1280, 800),
    );
    expect(tester.getSize(find.byType(Table)).width, greaterThan(895));
    expect(find.byType(Flow), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
