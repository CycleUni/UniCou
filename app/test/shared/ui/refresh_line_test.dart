import 'dart:async';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

Widget _app(Widget page) => MaterialApp(theme: AppTheme.light(), home: page);

Widget _list([String name = 'row']) => ListView(children: [for (var i = 0; i < 60; i++) SizedBox(height: 40, child: Text('$name $i'))]);

Widget _strip() => const SizedBox(key: ValueKey('strip'), height: 32);

/// The line painters that draw something now, as their rectangles on screen.
List<Rect> _lines(WidgetTester tester) {
  final out = <Rect>[];
  for (final e in find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_InkLine').evaluate()) {
    final box = e.renderObject! as RenderBox;
    final canvas = TestRecordingCanvas();
    (e.widget as CustomPaint).painter!.paint(canvas, box.size);
    if (canvas.invocations.isNotEmpty) out.add(box.localToGlobal(Offset.zero) & box.size);
  }
  return out;
}

/// How many pixels the head's line has on screen. Unlike [_lines] this reads what was last painted, so a line that was
/// never repainted away still counts.
Future<int> _inked(WidgetTester tester) async {
  final paint = find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_InkLine').first;
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.ancestor(of: paint, matching: find.byType(RepaintBoundary)).first);
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = (await image.toByteData())!;
    image.dispose();
    var n = 0;
    for (var i = 3; i < bytes.lengthInBytes; i += 4) {
      if (bytes.getUint8(i) != 0) n++;
    }
    return n;
  }))!;
}

/// Pulls [row] down and keeps hold of it.
Future<TestGesture> _pull(WidgetTester tester, String row, [double by = 200]) async {
  final gesture = await tester.startGesture(tester.getCenter(find.text(row)));
  for (var i = 0; i < 10; i++) {
    await gesture.moveBy(Offset(0, by / 10));
    await tester.pump();
  }
  return gesture;
}

Future<void> _release(WidgetTester tester, TestGesture gesture) async {
  await gesture.up();
  // The list settles back while the stroke keeps running, so there is nothing to settle for.
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The line lies on the lower edge of the title's row, above the [tabs] of the head if it has any, and it spans the page.
void _expectOnHead(WidgetTester tester, {Finder? tabs}) {
  final head = tester.getRect(find.byType(UTopBar).last);
  final line = _lines(tester).single;
  expect(line.bottom, tabs == null ? head.bottom : tester.getRect(tabs).top);
  expect(line.left, head.left);
  expect(line.width, head.width);
}

void main() {
  testWidgets('the line lies on the head, above the strip and what is over the list', (tester) async {
    await tester.pumpWidget(
      _app(
        UPage(
          title: const Text('公告'),
          strip: _strip(),
          body: Column(
            children: [
              UButton(key: const ValueKey('new'), onPressed: () {}, label: const Text('新增')),
              Expanded(
                child: URefresh(onRefresh: () async {}, child: _list()),
              ),
            ],
          ),
        ),
      ),
    );
    final listTop = tester.getTopLeft(find.byType(ListView)).dy;
    expect(_lines(tester), isEmpty);
    final gesture = await _pull(tester, 'row 1');
    _expectOnHead(tester);
    expect(_lines(tester).single.top, lessThan(tester.getTopLeft(find.byKey(const ValueKey('strip'))).dy + 1));
    expect(_lines(tester).single.bottom, lessThan(tester.getTopLeft(find.byKey(const ValueKey('new'))).dy));
    // The line takes no room.
    expect(tester.getTopLeft(find.byType(URefresh)).dy, lessThanOrEqualTo(listTop));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_lines(tester), isEmpty);
  });

  testWidgets('it stays on the head with the title folded', (tester) async {
    final done = Completer<void>();
    await tester.pumpWidget(
      _app(
        UPage(
          // Two lines of title, so that folding it makes the head shorter.
          title: const Text('很長的課程名稱很長的課程名稱很長的課程名稱很長的課程名稱很長的課程名稱很長的課程名稱'),
          body: URefresh(onRefresh: () => done.future, child: _list()),
        ),
      ),
    );
    await _release(tester, await _pull(tester, 'row 1'));
    _expectOnHead(tester);
    final open = _lines(tester).single.top;
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pump(const Duration(seconds: 1));
    _expectOnHead(tester);
    expect(_lines(tester).single.top, lessThan(open));
    done.complete();
    await tester.pumpAndSettle();
    expect(_lines(tester), isEmpty);
  });

  testWidgets('it is in the same place on pages laid out differently', (tester) async {
    Future<Rect> at(Widget body) async {
      await tester.pumpWidget(_app(UPage(key: UniqueKey(), title: const Text('課程'), body: body)));
      final gesture = await _pull(tester, 'row 1');
      final line = _lines(tester).single;
      await gesture.up();
      await tester.pumpAndSettle();
      return line;
    }

    Widget refresh() => URefresh(onRefresh: () async {}, child: _list());
    final plain = await at(refresh());
    final padded = await at(
      Column(
        children: [
          const SizedBox(height: 120),
          Expanded(
            child: Padding(padding: const EdgeInsets.all(24), child: refresh()),
          ),
        ],
      ),
    );
    expect(padded, plain);
  });

  testWidgets('a framed page with tabs has one line, between its title and its tabs, and one busy label', (tester) async {
    final semantics = tester.ensureSemantics();
    final done = Completer<void>();
    var n = 0;
    await tester.pumpWidget(
      _app(
        // The outer shell has no head; the course frame has one with a strip of tabs; the tab may be a headless page.
        UPage(
          body: UPage(
            title: const Text('課程'),
            headerBottom: const PreferredSize(
              preferredSize: Size.fromHeight(48),
              child: SizedBox(key: ValueKey('tabs'), height: 48),
            ),
            body: UPage(
              body: URefresh(
                onRefresh: () {
                  n++;
                  return done.future;
                },
                child: _list(),
              ),
            ),
          ),
        ),
      ),
    );
    await _release(tester, await _pull(tester, 'row 1'));
    expect(n, 1);
    _expectOnHead(tester, tabs: find.byKey(const ValueKey('tabs')));
    final label = const DefaultMaterialLocalizations().refreshIndicatorSemanticLabel;
    expect(find.bySemanticsLabel(label), findsOneWidget);
    done.complete();
    await tester.pumpAndSettle();
    expect(_lines(tester), isEmpty);
    expect(find.bySemanticsLabel(label), findsNothing);
    semantics.dispose();
  });

  testWidgets('a page with its own head inside a frame takes the line itself', (tester) async {
    await tester.pumpWidget(
      _app(
        UPage(
          title: const Text('課程'),
          body: UPage(
            title: const Text('紀錄'),
            body: URefresh(onRefresh: () async {}, child: _list()),
          ),
        ),
      ),
    );
    final gesture = await _pull(tester, 'row 1');
    _expectOnHead(tester);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('it spans the page beside a camera too', (tester) async {
    tester.view.padding = const FakeViewPadding(left: 120, right: 60);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        UPage(
          title: const Text('課程'),
          body: URefresh(onRefresh: () async {}, child: _list()),
        ),
      ),
    );
    final gesture = await _pull(tester, 'row 1');
    _expectOnHead(tester);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('without a head the line is at the top of the list', (tester) async {
    for (final page in <Widget Function(Widget)>[
      (body) => UPage(
        body: Padding(padding: const EdgeInsets.only(top: 40), child: body),
      ),
      (body) => Scaffold(
        body: Padding(padding: const EdgeInsets.only(top: 40), child: body),
      ),
    ]) {
      await tester.pumpWidget(_app(page(URefresh(key: UniqueKey(), onRefresh: () async {}, child: _list()))));
      final gesture = await _pull(tester, 'row 1');
      expect(_lines(tester).single.top, tester.getTopLeft(find.byType(URefresh)).dy);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_lines(tester), isEmpty);
    }
  });

  testWidgets('disposing a busy one leaves no line', (tester) async {
    final done = Completer<void>();
    Widget page({required bool list}) => _app(
      UPage(
        title: const Text('課程'),
        body: list ? URefresh(onRefresh: () => done.future, child: _list()) : const SizedBox.shrink(),
      ),
    );
    await tester.pumpWidget(page(list: true));
    await _release(tester, await _pull(tester, 'row 1'));
    expect(_lines(tester), hasLength(1));
    expect(await _inked(tester), greaterThan(0));
    await tester.pumpWidget(page(list: false));
    await tester.pump();
    expect(_lines(tester), isEmpty);
    expect(await _inked(tester), 0);
    done.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('two under one head do not clear each other', (tester) async {
    final first = Completer<void>();
    final second = Completer<void>();
    await tester.pumpWidget(
      _app(
        UPage(
          title: const Text('課程'),
          body: Row(
            children: [
              Expanded(
                child: URefresh(onRefresh: () => first.future, child: _list('left')),
              ),
              Expanded(
                child: URefresh(onRefresh: () => second.future, child: _list('right')),
              ),
            ],
          ),
        ),
      ),
    );
    await _release(tester, await _pull(tester, 'left 1'));
    await _release(tester, await _pull(tester, 'right 1'));
    _expectOnHead(tester);
    second.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    _expectOnHead(tester);
    // A short pull on the other pane, let go, leaves the busy one's line.
    final short = await _pull(tester, 'right 1', 40);
    await _release(tester, short);
    _expectOnHead(tester);
    first.complete();
    await tester.pumpAndSettle();
    expect(_lines(tester), isEmpty);
  });

  testWidgets('a tab kept alive out of sight shows no line until it is back', (tester) async {
    final done = Completer<void>();
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    await tester.pumpWidget(
      _app(
        UPage(
          title: const Text('課程'),
          body: ValueListenableBuilder(
            valueListenable: shown,
            builder: (context, on, _) => Offstage(
              offstage: !on,
              child: TickerMode(
                enabled: on,
                child: URefresh(onRefresh: () => done.future, child: _list()),
              ),
            ),
          ),
        ),
      ),
    );
    await _release(tester, await _pull(tester, 'row 1'));
    expect(_lines(tester), hasLength(1));
    expect(await _inked(tester), greaterThan(0));
    shown.value = false;
    await tester.pump();
    await tester.pump();
    expect(_lines(tester), isEmpty);
    expect(await _inked(tester), 0);
    shown.value = true;
    await tester.pump();
    await tester.pump();
    _expectOnHead(tester);
    expect(await _inked(tester), greaterThan(0));
    done.complete();
    await tester.pumpAndSettle();
    expect(_lines(tester), isEmpty);
    expect(await _inked(tester), 0);
  });
}
