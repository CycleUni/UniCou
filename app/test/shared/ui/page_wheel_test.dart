// The wheel turns the page wherever the pointer is over it (lib/shared/ui/page_wheel.dart).
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/list_detail.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/pump.dart';

const _size = Size(1920, 1080);

Widget _rows(String key, {double height = 3000, bool reverse = false}) => ListView(
  key: ValueKey(key),
  reverse: reverse,
  children: [SizedBox(height: height)],
);

double _at(WidgetTester tester, String key) =>
    tester.state<ScrollableState>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Scrollable)).first).position.pixels;

Future<void> _wheel(WidgetTester tester, Offset at, [double dy = 100]) async {
  await tester.sendEventToBinding(PointerScrollEvent(position: at, scrollDelta: Offset(0, dy), kind: PointerDeviceKind.mouse));
  await tester.pump();
}

void main() {
  testWidgets('over the head and the empty sides the page scrolls, and by the same step as over its content', (tester) async {
    await pumpApp(
      tester,
      UPage(
        title: const Text('Title'),
        body: Center(child: SizedBox(width: 400, child: _rows('list'))),
      ),
      size: _size,
    );
    var expected = 0.0;
    for (final at in const [Offset(4, 500), Offset(1916, 500), Offset(960, 20), Offset(960, 500)]) {
      await _wheel(tester, at);
      expect(_at(tester, 'list'), expected += 100, reason: '$at');
    }
    await _wheel(tester, const Offset(4, 500), -1000);
    expect(_at(tester, 'list'), 0);
  });

  testWidgets('a scroll view inside the page keeps the wheel while it can move; at its end the page goes on', (tester) async {
    await pumpApp(
      tester,
      UPage(
        body: ListView(
          key: const ValueKey('page'),
          children: [
            SizedBox(height: 300, child: _rows('inner', height: 400)),
            const SizedBox(height: 3000),
          ],
        ),
      ),
      size: _size,
    );
    await _wheel(tester, const Offset(900, 100));
    expect((_at(tester, 'inner'), _at(tester, 'page')), (100, 0));
    await _wheel(tester, const Offset(900, 100));
    expect((_at(tester, 'inner'), _at(tester, 'page')), (100, 100));
  });

  testWidgets('a dialog does not scroll the page behind it', (tester) async {
    await pumpApp(
      tester,
      UPage(
        body: Column(
          children: [
            Builder(
              builder: (context) => UButton(
                onPressed: () => showUDialog<void>(
                  context: context,
                  builder: (_) => const UDialog(title: Text('Dialog'), content: Text('text')),
                ),
                label: const Text('Open'),
              ),
            ),
            Expanded(child: _rows('list')),
          ],
        ),
      ),
      size: _size,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    for (final at in [tester.getCenter(find.text('Dialog')), const Offset(4, 500)]) {
      await _wheel(tester, at);
      expect(_at(tester, 'list'), 0, reason: '$at');
    }
  });

  testWidgets('two panes: the one under the pointer; over a pane with nothing to scroll, the other', (tester) async {
    Future<void> show(Widget? detail) => pumpApp(
      tester,
      UPage(
        body: ListDetail(
          list: _rows('list'),
          detail: detail,
          placeholder: const Center(child: Text('Pick one')),
        ),
      ),
      size: _size,
    );
    await show(_rows('detail'));
    await _wheel(tester, const Offset(100, 500));
    expect((_at(tester, 'list'), _at(tester, 'detail')), (100, 0));
    await _wheel(tester, const Offset(1900, 500));
    expect((_at(tester, 'list'), _at(tester, 'detail')), (100, 100));
    await show(null);
    await _wheel(tester, const Offset(1900, 500));
    expect(_at(tester, 'list'), 200);
  });

  testWidgets('a list that starts at its end goes the way of the wheel; Shift is not for it', (tester) async {
    await pumpApp(
      tester,
      UPage(
        body: Center(child: SizedBox(width: 400, child: _rows('list', reverse: true))),
      ),
      size: _size,
    );
    await _wheel(tester, const Offset(4, 500), -100);
    expect(_at(tester, 'list'), 100);
    await _wheel(tester, const Offset(4, 500), 60);
    expect(_at(tester, 'list'), 40);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await _wheel(tester, const Offset(4, 500), -100);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(_at(tester, 'list'), 40);
  });

  testWidgets('a mouse has a scrollbar at the edge of the page to drag, and only while there is something to scroll', (tester) async {
    for (final (height, shown) in [(3000.0, true), (100.0, false)]) {
      await pumpApp(
        tester,
        ScrollConfiguration(
          behavior: const UScrollBehavior(),
          child: UPage(body: _rows('list', height: height)),
        ),
        size: _size,
      );
      expect(tester.getRect(find.byType(RawScrollbar)).right, 1920);
      await tester.dragFrom(const Offset(1914, 20), const Offset(0, 200), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(_at(tester, 'list'), shown ? greaterThan(300) : 0);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
