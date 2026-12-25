import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/page_name.dart';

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

  testWidgets('a body barely taller than the screen does not leave the title half-folded', (tester) async {
    // Just past the viewport (600 high, less the head): a few pixels of scroll, far less than twice the fold distance.
    final short = ListView(children: [for (var i = 0; i < 14; i++) SizedBox(height: 40, child: Text('row $i'))]);
    await tester.pumpWidget(_app(UPage(title: const Text('課表'), body: short)));
    final title = find.descendant(of: find.byType(UTopBar), matching: find.text('課表'));
    final open = tester.getSize(title).height;
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(title, findsOneWidget);
    expect(tester.getSize(title).height, open);
  });

  testWidgets('largeTitle: false and dialog-like pages keep the slim head', (tester) async {
    await tester.pumpWidget(_app(UPage(title: const Text('編輯'), largeTitle: false, body: _list())));
    expect(tester.getSize(find.byType(UTopBar)).height, UTopBar.height);
    await tester.pumpWidget(_app(UPage(title: const Text('編輯'), leading: const UCloseButton(), body: _list())));
    expect(tester.getSize(find.byType(UTopBar)).height, UTopBar.height);
  });

  group('showTitle: false', () {
    // Opened over another page, so there is a way back.
    Future<void> push(WidgetTester tester, {required bool showTitle}) async {
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: AppTheme.light(), home: const SizedBox()));
      final page = UPage(
        title: const Text('考試'),
        showTitle: showTitle,
        actions: [UButton.quiet(key: const ValueKey('add'), onPressed: () {}, label: const Text('資料'))],
        body: _list(),
      );
      unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(builder: (_) => page)));
      await tester.pumpAndSettle();
    }

    testWidgets('names the page without drawing the title; back and actions stay where they were', (tester) async {
      final semantics = tester.ensureSemantics();
      final back = find.byType(UBackButton);
      final add = find.byKey(const ValueKey('add'));
      await push(tester, showTitle: true);
      final (backWas, addWas) = (tester.getRect(back), tester.getRect(add));

      await push(tester, showTitle: false);
      expect(find.text('考試'), findsNothing);
      expectNamedNotShown(tester, '考試');
      for (final (now, was) in [(tester.getRect(back), backWas), (tester.getRect(add), addWas)]) {
        expect(now.center, offsetMoreOrLessEquals(was.center, epsilon: 1));
        expect(now.width, was.width);
        expect(now.height, greaterThanOrEqualTo(was.height));
      }
      expect(headHeight(tester), UTopBar.height);

      // Nothing folds, so scrolling moves nothing in the head.
      final at = tester.getRect(back);
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getRect(back), at);
      expect(headHeight(tester), UTopBar.height);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.byType(UPage), findsNothing);
      semantics.dispose();
    });

    testWidgets('no button either: no empty band, still a heading; the safe area is kept', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.padding = const FakeViewPadding(top: 90); // 30 dp at the test's 3x
      addTearDown(tester.view.resetPadding);
      await tester.pumpWidget(_app(UPage(title: const Text('考試'), showTitle: false, body: _list())));
      expectNamedNotShown(tester, '考試');
      expect(headHeight(tester), inInclusiveRange(30, 34));
      expect(tester.getTopLeft(find.text('row 0')).dy, inInclusiveRange(30, 34));
      semantics.dispose();
    });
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

  testWidgets('a top-level page (no back) is one line: actions beside the big title, then up in the running head', (tester) async {
    await tester.pumpWidget(
      _app(
        UPage(
          title: const Text('課程'),
          actions: [UButton.quiet(key: const ValueKey('add'), onPressed: () {}, label: const Text('新增'))],
          body: _list(),
        ),
      ),
    );
    final title = find.descendant(of: find.byType(UTopBar), matching: find.text('課程'));
    final add = find.byKey(const ValueKey('add'));
    expect(tester.getCenter(add).dy, closeTo(tester.getCenter(title).dy, 12));
    expect(tester.getSize(find.byType(UTopBar)).height, lessThan(UTopBar.height + 48));

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(add, findsOneWidget);
    expect(tester.getSize(find.byType(UTopBar)).height, lessThanOrEqualTo(UTopBar.height + 1));
  });

  testWidgets('pull to refresh: a short pull does nothing, a full pull reloads once', (tester) async {
    var n = 0;
    await tester.pumpWidget(
      _app(
        UPage(
          title: const Text('課程'),
          body: URefresh(
            onRefresh: () async => n++,
            child: ListView(children: const [SizedBox(height: 40, child: Text('only row'))]),
          ),
        ),
      ),
    );
    await tester.drag(find.text('only row'), const Offset(0, 30));
    await tester.pumpAndSettle();
    expect(n, 0);
    await tester.fling(find.text('only row'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(n, 1);
  });
}
