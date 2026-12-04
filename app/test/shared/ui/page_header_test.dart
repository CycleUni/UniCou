import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

Widget _app(Widget page) => MaterialApp(theme: AppTheme.light(), home: page);

Widget _list() => ListView(children: [for (var i = 0; i < 60; i++) SizedBox(height: 40, child: Text('row $i'))]);

void main() {
  testWidgets('the big title folds into the running head as the page scrolls', (tester) async {
    await tester.pumpWidget(_app(UPage(title: const Text('課程'), body: _list())));
    final bar = find.byType(UTopBar);
    final title = find.descendant(of: bar, matching: find.text('課程'));
    expect(title, findsOneWidget);
    final big = tester.getSize(title).height;
    final bigLeft = tester.getTopLeft(title).dx;

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    // Only the small title is left: smaller, centred in a running head no taller than its row.
    expect(title, findsOneWidget);
    expect(tester.getSize(title).height, lessThan(big));
    expect(tester.getCenter(title).dx, closeTo(tester.getCenter(bar).dx, 1));
    expect(tester.getSize(bar).height, lessThanOrEqualTo(UTopBar.height + 1));

    await tester.drag(find.byType(ListView), const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(tester.getSize(title).height, big);
    expect(tester.getTopLeft(title).dx, bigLeft);
  });

  testWidgets('largeTitle: false and dialog-like pages keep the slim head', (tester) async {
    await tester.pumpWidget(_app(UPage(title: const Text('編輯'), largeTitle: false, body: _list())));
    expect(tester.getSize(find.byType(UTopBar)).height, UTopBar.height);
    await tester.pumpWidget(_app(UPage(title: const Text('編輯'), leading: const UCloseButton(), body: _list())));
    expect(tester.getSize(find.byType(UTopBar)).height, UTopBar.height);
  });

  testWidgets('main actions sit in the head; there is no floating button', (tester) async {
    await tester.pumpWidget(
      _app(
        UPage(
          title: const Text('課程'),
          actions: [UButton.quiet(key: const ValueKey('add'), onPressed: () {}, label: const Text('新增'))],
          body: _list(),
        ),
      ),
    );
    expect(find.descendant(of: find.byType(UTopBar), matching: find.byKey(const ValueKey('add'))), findsOneWidget);
  });
}
