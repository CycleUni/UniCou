import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

const _target = ValueKey('target');
const _window = Size(400, 300);

void main() {
  /// The label of a control at [at], with the pointer on the control.
  Future<Rect> label(WidgetTester tester, Alignment at, {String message = 'Close this notice', EdgeInsets insets = EdgeInsets.zero}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = _window
      ..padding = FakeViewPadding(left: insets.left, top: insets.top, right: insets.right, bottom: insets.bottom);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Align(
          alignment: at,
          child: UTooltip(
            message: message,
            child: const SizedBox(key: _target, width: 40, height: 40),
          ),
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byKey(_target)));
    await tester.pumpAndSettle();
    final box = tester.getRect(find.ancestor(of: find.text(message), matching: find.byType(DecoratedBox)).first);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    return box;
  }

  Rect target(WidgetTester tester) => tester.getRect(find.byKey(_target));

  testWidgets('below the middle of its control where there is room', (tester) async {
    final box = await label(tester, Alignment.center);
    expect(box.top, target(tester).bottom + 8);
    expect(box.center.dx, closeTo(target(tester).center.dx, 0.5));
  });

  testWidgets('above a control at the bottom, and inside the window at every edge and corner', (tester) async {
    for (final insets in const [EdgeInsets.zero, EdgeInsets.fromLTRB(20, 24, 12, 34)]) {
      for (final x in const [-1.0, 0.0, 1.0]) {
        for (final y in const [-1.0, 0.0, 1.0]) {
          final box = await label(tester, Alignment(x, y), insets: insets);
          final room = (insets + const EdgeInsets.all(8)).deflateRect(Offset.zero & _window);
          expect(room.expandToInclude(box), room, reason: '($x, $y) $insets: $box');
          expect(y == 1 ? box.bottom <= target(tester).top : box.top >= target(tester).bottom, isTrue, reason: '($x, $y) $insets');
        }
      }
    }
  });

  testWidgets('a text wider than the window wraps', (tester) async {
    final box = await label(tester, Alignment.bottomRight, message: 'A long label that says a lot more than fits on a line ' * 2);
    expect(box.left, greaterThanOrEqualTo(8));
    expect(box.right, lessThanOrEqualTo(_window.width - 8));
    expect(box.height, greaterThan(40));
    expect(box.bottom, lessThanOrEqualTo(target(tester).top));
  });

  testWidgets('goes along with its control and takes no pointer events', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = _window;
    addTearDown(tester.view.reset);
    final scroll = ScrollController(initialScrollOffset: 100);
    addTearDown(scroll.dispose);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: ListView(
          controller: scroll,
          children: [
            const SizedBox(height: 200),
            const Center(
              child: UTooltip(
                message: 'Label',
                child: SizedBox(key: _target, width: 40, height: 40),
              ),
            ),
            GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps++, child: const SizedBox(height: 600)),
          ],
        ),
      ),
    );
    final press = await tester.startGesture(tester.getCenter(find.byKey(_target)));
    await tester.pump(const Duration(seconds: 1));
    final before = tester.getTopLeft(find.text('Label'));
    scroll.jumpTo(130);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Label')), before - const Offset(0, 30));
    await tester.tapAt(tester.getCenter(find.text('Label')));
    expect(taps, 1);
    await press.up();
    await tester.pumpAndSettle();
    expect(find.text('Label'), findsNothing);
  });
}
