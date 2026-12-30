import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/stat_tiles.dart';

import '../../helpers/pump.dart';

void main() {
  const a = ValueKey('a');

  testWidgets('a small child starts at the edge of the column: in the middle of a tablet, at the margin of a desktop window', (
    tester,
  ) async {
    Future<void> show(Size size) => pumpApp(
      tester,
      const UPage(
        body: Column(
          children: [
            PageColumn(
              width: PageWidth.form,
              child: Align(
                alignment: Alignment.topLeft,
                heightFactor: 1,
                child: SizedBox(key: a, width: 50, height: 20),
              ),
            ),
          ],
        ),
      ),
      size: size,
    );
    await show(const Size(1000, 800));
    expect(tester.getTopLeft(find.byKey(a)).dx, (1000 - 752) / 2);
    expect(tester.getSize(find.byType(PageColumn)).height, 20);
    await show(const Size(1920, 1080));
    expect(tester.getTopLeft(find.byKey(a)).dx, 0);
  });

  testWidgets('a scroll view with a column for its content is as wide as the page', (tester) async {
    for (final (window, width, left, right) in [
      (1920.0, PageWidth.list, 16.0, 1904.0),
      (1920.0, PageWidth.form, 16.0, 976.0),
      (1920.0, PageWidth.reading, 600.0, 1320.0),
      (1000.0, PageWidth.list, 96.0, 904.0),
      (390.0, PageWidth.form, 16.0, 374.0),
    ]) {
      await pumpApp(
        tester,
        UPage(
          body: PageInsets(
            width: width,
            padding: const EdgeInsets.all(16),
            builder: (context, padding) => ListView(
              padding: padding,
              children: const [SizedBox(key: a, height: 20)],
            ),
          ),
        ),
        size: Size(window, 800),
      );
      final row = tester.getRect(find.byKey(a));
      expect((row.left, row.right), (left, right), reason: '$window $width');
      expect(tester.getSize(find.byType(ListView)).width, window);
    }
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
