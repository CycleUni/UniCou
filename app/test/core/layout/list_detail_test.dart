import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/list_detail.dart';

import '../../helpers/pump.dart';

const _list = Key('list');
const _detail = Key('detail');

/// A ListDetail behind an 80 dp rail, as in the app, at [width] with the given fold or hinge (window coordinates).
Future<void> _pump(WidgetTester tester, double width, {DisplayFeature? feature}) async {
  if (feature != null) {
    tester.view.displayFeatures = [feature];
    addTearDown(tester.view.resetDisplayFeatures);
  }
  await pumpApp(
    tester,
    const Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 80),
        Expanded(
          child: ListDetail(
            list: ColoredBox(key: _list, color: Color(0xFF000000)),
            detail: ColoredBox(key: _detail, color: Color(0xFF000000)),
          ),
        ),
      ],
    ),
    size: Size(width, 900),
  );
}

DisplayFeature _vertical(double left, double right, DisplayFeatureType type, DisplayFeatureState state) =>
    DisplayFeature(bounds: Rect.fromLTRB(left, 0, right, 900), type: type, state: state);

void main() {
  testWidgets('a phone shows one pane; from 600 dp both, the list narrower on medium widths', (tester) async {
    await _pump(tester, 390);
    expect(find.byKey(_list), findsNothing);
    expect(find.byKey(_detail), findsOneWidget);

    await _pump(tester, 700);
    // 620 dp beside the rail: the list takes 40 % of it rather than its full 360 dp.
    expect(tester.getRect(find.byKey(_list)).width, 248);
    expect(tester.getRect(find.byKey(_detail)).left, greaterThan(80 + 248));

    await _pump(tester, 1000);
    expect(tester.getRect(find.byKey(_list)).width, 360);
  });

  testWidgets('a half-opened fold or a hinge splits the panes where the screen does', (tester) async {
    await _pump(tester, 800, feature: _vertical(400, 400, DisplayFeatureType.fold, DisplayFeatureState.postureHalfOpened));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_list)).right, 400);
    expect(tester.getRect(find.byKey(_detail)).left, closeTo(400, 1));

    // A hinge hides a strip of the window: nothing goes under it.
    await _pump(tester, 1100, feature: _vertical(540, 568, DisplayFeatureType.hinge, DisplayFeatureState.unknown));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_list)).right, 540);
    expect(tester.getRect(find.byKey(_detail)).left, 568);
  });

  testWidgets('a flat fold, a fold across the screen, or one too near the edge keeps the usual split', (tester) async {
    await _pump(tester, 800, feature: _vertical(400, 400, DisplayFeatureType.fold, DisplayFeatureState.postureFlat));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_list)).width, 288);

    await _pump(
      tester,
      800,
      feature: const DisplayFeature(
        bounds: Rect.fromLTRB(0, 450, 800, 450),
        type: DisplayFeatureType.fold,
        state: DisplayFeatureState.postureHalfOpened,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_list)).width, 288);

    // Only 120 dp would be left for the list: not worth it.
    await _pump(tester, 800, feature: _vertical(200, 200, DisplayFeatureType.fold, DisplayFeatureState.postureHalfOpened));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_list)).width, 288);
  });

  testWidgets('callers ask ListDetail, not the size class, whether to push a page or show it beside the list', (tester) async {
    late bool two;
    Future<void> at(double width) => pumpApp(
      tester,
      Builder(
        builder: (context) {
          two = ListDetail.showsTwoPanes(context);
          return const SizedBox();
        },
      ),
      size: Size(width, 900),
    );
    await at(599);
    expect(two, isFalse);
    await at(600);
    expect(two, isTrue);
  });
}
