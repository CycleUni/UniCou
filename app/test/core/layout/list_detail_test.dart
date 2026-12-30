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
  testWidgets('a phone and a small window show one pane; from 680 dp both, the list never crammed nor over half', (tester) async {
    await _pump(tester, 390);
    expect(find.byKey(_list), findsNothing);
    expect(find.byKey(_detail), findsOneWidget);

    await _pump(tester, 679);
    expect(find.byKey(_list), findsNothing);

    await _pump(tester, 680);
    expect(tester.getRect(find.byKey(_list)).width, 280);
    expect(tester.getRect(find.byKey(_detail)).width, closeTo(320, 2));

    await _pump(tester, 700);
    expect(tester.getRect(find.byKey(_list)).width, 280);
    expect(tester.getRect(find.byKey(_detail)).left, greaterThan(80 + 280));

    // 760 dp beside the rail: 40 % of it rather than the full 360 dp.
    await _pump(tester, 840);
    expect(tester.getRect(find.byKey(_list)).width, 304);

    await _pump(tester, 1000);
    expect(tester.getRect(find.byKey(_list)).width, 360);
  });

  testWidgets('a very wide window gives the list some more room, up to a third', (tester) async {
    for (final (window, list) in [(1280.0, 360.0), (1520.0, 360.0), (1920.0, 460.0), (2560.0, 480.0)]) {
      await _pump(tester, window);
      expect(tester.getRect(find.byKey(_list)), Rect.fromLTRB(80, 0, 80 + list, 900), reason: '$window');
      expect(tester.getRect(find.byKey(_detail)).right, window);
    }
  });

  testWidgets('with nothing to pick the list has the whole page and no placeholder stands beside it; a detail still opens', (tester) async {
    for (final (none, detail) in [(true, false), (false, false), (true, true)]) {
      await pumpApp(
        tester,
        ListDetail(
          list: const SizedBox.expand(key: _list),
          detail: detail ? const SizedBox.expand(key: _detail) : null,
          placeholder: const Text('pick one'),
          nothingToPick: none,
        ),
        size: const Size(1920, 900),
      );
      final alone = none && !detail;
      expect(tester.getSize(find.byKey(_list)).width, alone ? 1920 : 480);
      expect(find.text('pick one'), alone || detail ? findsNothing : findsOneWidget);
      expect(find.byKey(_detail), detail ? findsOneWidget : findsNothing);
    }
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
          two = ListDetail.isSideBySide(context);
          return const SizedBox();
        },
      ),
      size: Size(width, 900),
    );
    await at(679);
    expect(two, isFalse);
    await at(680);
    expect(two, isTrue);

    // A half-open device keeps a pane on either side of its fold.
    tester.view.displayFeatures = [_vertical(310, 310, DisplayFeatureType.fold, DisplayFeatureState.postureHalfOpened)];
    addTearDown(tester.view.resetDisplayFeatures);
    await at(620);
    expect(two, isTrue);
  });
}
