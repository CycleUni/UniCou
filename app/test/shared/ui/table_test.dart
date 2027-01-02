// The horizontal scroll bar of wide tables for mouse users (docs/02-SDD.md §22.83).
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

final _desktop = TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows});

const _bar = ValueKey('table-scrollbar');

void main() {
  Future<void> pump(
    WidgetTester tester, {
    int columns = 20,
    int rows = 40,
    TextDirection direction = TextDirection.ltr,
    Size size = const Size(800, 600),
  }) async {
    tester.view.physicalSize = size * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        scrollBehavior: const UScrollBehavior(),
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            // As in the app: the page text can be selected with the mouse.
            body: SelectionArea(
              child: ListView(
                key: const ValueKey('page'),
                padding: const EdgeInsets.all(16),
                children: [
                  const Text('above'),
                  UTable(
                    columns: [for (var i = 0; i < columns; i++) UColumn(label: 'Column $i')],
                    rows: [
                      for (var r = 0; r < rows; r++)
                        URowData(cells: [for (var i = 0; i < columns; i++) i == 0 ? Text('Row $r') : Text('$r/$i')]),
                    ],
                  ),
                  const Text('below'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  ScrollPosition across(WidgetTester tester) =>
      tester.state<ScrollableState>(find.descendant(of: find.byType(UTable), matching: find.byType(Scrollable)).first).position;
  ScrollPosition down(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(of: find.byKey(const ValueKey('page')), matching: find.byType(Scrollable)).first)
      .position;

  Future<void> wheel(WidgetTester tester, Offset at, Offset delta) async {
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
    await tester.sendEventToBinding(mouse.scroll(delta));
    await tester.pumpAndSettle();
  }

  testWidgets('cut-off columns show a bar in view at once, and at the end it covers no row', (tester) async {
    await pump(tester);
    expect(down(tester).maxScrollExtent, greaterThan(0));
    // The table goes on below the window; the bar does not.
    expect(tester.getRect(find.byKey(_bar)).bottom, closeTo(600, 1));
    expect(find.byKey(_bar).hitTestable(), findsOneWidget);
    expect(
      find.descendant(of: find.byType(UTable), matching: find.byType(RawScrollbar)),
      findsNothing,
      reason: 'one bar only',
    );

    down(tester).jumpTo(300);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_bar)).bottom, closeTo(600, 1));

    down(tester).jumpTo(down(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_bar)).top, greaterThanOrEqualTo(tester.getRect(find.text('Row 39')).bottom));
    expect(tester.getRect(find.byKey(_bar)).bottom, lessThanOrEqualTo(tester.getRect(find.text('below')).top));
  }, variant: _desktop);

  testWidgets('the bar follows the window when it changes size, and goes when everything fits', (tester) async {
    await pump(tester);
    await pump(tester, size: const Size(800, 400));
    expect(tester.getRect(find.byKey(_bar)).bottom, closeTo(400, 1));
    await pump(tester, columns: 3);
    expect(find.byKey(_bar), findsNothing);
  }, variant: _desktop);

  testWidgets('dragging the bar moves the columns, a click beside the thumb moves one page', (tester) async {
    await pump(tester);
    final bar = tester.getRect(find.byKey(_bar));
    final max = across(tester).maxScrollExtent;
    await tester.dragFrom(bar.centerLeft + const Offset(20, 0), const Offset(100, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(across(tester).pixels, inExclusiveRange(50, max));
    await tester.dragFrom(bar.centerLeft + const Offset(140, 0), Offset(bar.width, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(across(tester).pixels, max);
    await tester.tapAt(bar.centerLeft + const Offset(4, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(across(tester).pixels, lessThan(max));
  }, variant: _desktop);

  testWidgets('Shift and the wheel move the columns, the wheel alone the page', (tester) async {
    await pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await wheel(tester, const Offset(300, 300), const Offset(0, 120));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(across(tester).pixels, 120);
    expect(down(tester).pixels, 0);
    await wheel(tester, const Offset(300, 300), const Offset(0, 120));
    expect(across(tester).pixels, 120);
    expect(down(tester).pixels, 120);
  }, variant: _desktop);

  testWidgets('Tab reaches the bar; the arrows, Home and End move the columns', (tester) async {
    await pump(tester);
    var tabs = 0;
    bool there() => find
        .descendant(of: find.byKey(_bar), matching: find.byElementPredicate((e) => e == FocusManager.instance.primaryFocus?.context))
        .evaluate()
        .isNotEmpty;
    while (!there() && tabs++ < 5) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final step = across(tester).pixels;
    expect(step, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(across(tester).pixels, across(tester).maxScrollExtent);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(across(tester).pixels, across(tester).maxScrollExtent - step);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(across(tester).pixels, 0);
    expect(down(tester).pixels, 0);
  }, variant: _desktop);

  testWidgets('right to left: the bar starts at the right and moves with the hand', (tester) async {
    await pump(tester, direction: TextDirection.rtl);
    final bar = tester.getRect(find.byKey(_bar));
    await tester.dragFrom(bar.centerRight - const Offset(20, 0), const Offset(-100, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(across(tester).pixels, greaterThan(50));
  }, variant: _desktop);

  testWidgets('phones have no bar and no room kept for one', (tester) async {
    await pump(tester, rows: 2, size: const Size(390, 844));
    expect(across(tester).maxScrollExtent, greaterThan(0));
    expect(find.byKey(_bar), findsNothing);
    expect(
      tester.getSize(find.byType(UTable)).height,
      closeTo(tester.getSize(find.descendant(of: find.byType(UTable), matching: find.byType(Table))).height, 0.01),
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('the bar has no unlabelled target for a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    expect(find.byKey(_bar), findsOneWidget);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  }, variant: _desktop);

  testWidgets('seat and student stand in the same place in every table, and a heading exactly over its cells', (tester) async {
    Future<List<Rect>> show(int more) async {
      tester.view.physicalSize = const Size(1920, 1080) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      void sort(int _, bool _) {}
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: UTable(
              columns: [
                UColumn(label: 'Seat', numeric: true, onSort: sort, width: UColumn.seatWidth),
                UColumn(label: 'Student', onSort: sort, width: UColumn.studentWidth),
                for (var i = 0; i < more; i++) UColumn(label: 'Column $i', numeric: true, onSort: sort),
              ],
              rows: [
                URowData(cells: [const Text('12'), const Text('Lin'), for (var i = 0; i < more; i++) Text('cell $i')]),
              ],
            ),
          ),
        ),
      );
      expect(tester.getRect(find.text('Seat')).right, tester.getRect(find.text('12')).right);
      expect(tester.getRect(find.text('Student')).left, tester.getRect(find.text('Lin')).left);
      for (var i = 0; i < more; i++) {
        expect(tester.getRect(find.text('Column $i')).right, tester.getRect(find.text('cell $i')).right);
      }
      expect(tester.getSize(find.byType(Table)).width, closeTo(1920, 2));
      return [tester.getRect(find.text('Seat')), tester.getRect(find.text('Student'))];
    }

    final few = await show(3);
    expect(few.first.right, lessThan(120));
    expect(await show(7), few);
  });

  // The seat and student columns ask for more than their text needs. On a laptop's window (1200 to 1728 wide) that room is
  // the first to go: a table whose text fits is never cut off for the sake of empty space.
  testWidgets('seat and student give up their spare room before a column is cut off', (tester) async {
    Future<void> show(double width) async {
      tester.view.physicalSize = Size(width, 800) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: UTable(
              columns: [
                const UColumn(label: 'Seat', numeric: true, width: UColumn.seatWidth),
                const UColumn(label: 'Student', width: UColumn.studentWidth),
                for (var i = 0; i < 6; i++) const UColumn(label: 'Rate', numeric: true),
              ],
              rows: [
                URowData(
                  cells: [
                    const Text('12'),
                    const Text('Lin'),
                    for (var i = 0; i < 6; i++) SizedBox(width: 120, child: Text('cell $i')),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // Six columns of 120 and their spacing leave less than the 368 the two ask for, but more than their text needs.
    await show(1210);
    expect(across(tester).maxScrollExtent, lessThanOrEqualTo(1));
    expect(find.byKey(_bar), findsNothing);
    expect(tester.getRect(find.byType(Table)).right, lessThanOrEqualTo(1210));
    expect(tester.getRect(find.text('Lin')).left, tester.getRect(find.text('Student')).left);

    // With room for all they are as wide as in every other table.
    await show(1512);
    expect(tester.getRect(find.text('Seat')).right, closeTo(UColumn.seatWidth - 12, 24));
    expect(find.byKey(_bar), findsNothing);
  }, variant: _desktop);
}
