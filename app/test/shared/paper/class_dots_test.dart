import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/core/theme/app_colors.dart';
import 'package:unicou_app/core/theme/class_time.dart';
import 'package:unicou_app/shared/paper/paper.dart';

import 'paper_widgets_test.dart' show host;

RenderObject _drawn(WidgetTester tester) =>
    tester.renderObject(find.descendant(of: find.byType(ClassDots), matching: find.byType(AnimatedBuilder)));

/// The colours of the circles drawn, in order (a dot a person; the viewer's own, once in, is a ring and a core).
List<Color> _circles(WidgetTester tester) {
  final canvas = TestRecordingCanvas();
  _drawn(tester).paint(TestRecordingPaintingContext(canvas), Offset.zero);
  return [
    for (final i in canvas.invocations)
      if (i.invocation.memberName == #drawCircle) (i.invocation.positionalArguments[2] as Paint).color,
  ];
}

Offset _mine(WidgetTester tester) {
  final canvas = TestRecordingCanvas();
  _drawn(tester).paint(TestRecordingPaintingContext(canvas), Offset.zero);
  return canvas.invocations
          .map((i) => i.invocation)
          .firstWhere(
            (i) => i.memberName == #drawCircle && (i.positionalArguments[2] as Paint).color.toARGB32() == AppColors.light.you.toARGB32(),
          )
          .positionalArguments[0]
      as Offset;
}

void main() {
  testWidgets('a dot a person: open until they are in, the late in the warning colour', (tester) async {
    const c = AppColors.light;
    await tester.pumpWidget(host(const ClassDots(total: 30, filled: 12, late: 2, seed: 'q1/1')));
    int of(Color color) => _circles(tester).where((d) => d.toARGB32() == color.toARGB32()).length;
    expect(_circles(tester), hasLength(30));
    expect(of(c.ink), 10);
    expect(of(c.warning), 2);
    expect(of(c.lineStrong), 18);
    expect(of(c.you), 0);
  });

  testWidgets('the viewer’s own dot keeps its place as the class comes in, and is full as soon as their answer is', (tester) async {
    Widget field(int filled, MyDot me) =>
        host(ClassDots(total: 30, filled: filled, seed: 'q1/1', me: me, mySeed: 's1'), disableAnimations: true);
    await tester.pumpWidget(field(0, MyDot.waiting));
    final at = _mine(tester);
    expect(_circles(tester), hasLength(30), reason: 'a ring');
    await tester.pumpWidget(field(20, MyDot.waiting));
    expect(_mine(tester), at);
    // The count is a moment behind.
    await tester.pumpWidget(field(0, MyDot.counted));
    expect(_mine(tester), at);
    expect(_circles(tester), hasLength(31), reason: 'the ring and its core');
  });

  testWidgets('a class of any size stays one dot a person, inside the height it was given', (tester) async {
    for (final n in [1, 7, 30, 120, 600]) {
      await tester.pumpWidget(host(ClassDots(total: n, filled: n, seed: 'a', maxDot: 24, maxHeight: 96)));
      expect(_circles(tester), hasLength(n));
      expect(tester.getSize(find.byType(ClassDots)).height, lessThanOrEqualTo(96), reason: '$n');
    }
  });

  testWidgets('no one yet, and more in than expected, are both drawn', (tester) async {
    await tester.pumpWidget(host(const ClassDots(total: 0, filled: 0, seed: 'a')));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(host(const ClassDots(total: 3, filled: 5, seed: 'a')));
    expect(_circles(tester), hasLength(5));
  });

  testWidgets('the dots of a vote have one size across the options and stand still without animations', (tester) async {
    await tester.pumpWidget(
      host(
        const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VoteDots(key: ValueKey('a'), count: 90, most: 90),
            VoteDots(key: ValueKey('b'), count: 3, most: 90),
          ],
        ),
        disableAnimations: true,
      ),
    );
    expect(tester.hasRunningAnimations, isFalse);
    // Three votes are one row of the dots ninety are drawn with.
    expect(tester.getSize(find.byKey(const ValueKey('b'))).height, lessThan(tester.getSize(find.byKey(const ValueKey('a'))).height));
    expect(find.byKey(const ValueKey('b')), paintsExactlyCountTimes(#drawCircle, 3));
  });

  testWidgets('class time turns the page to ink and back, and what is on it keeps its state', (tester) async {
    Widget page(bool on) => host(
      ClassTime(
        on: on,
        child: const Material(
          type: MaterialType.transparency,
          child: TextField(key: ValueKey('field')),
        ),
      ),
    );
    Color paper() => Theme.of(tester.element(find.byKey(const ValueKey('field')))).scaffoldBackgroundColor;
    await tester.pumpWidget(page(false));
    expect(paper(), AppTheme.light().scaffoldBackgroundColor);
    await tester.enterText(find.byKey(const ValueKey('field')), '寫到一半');
    await tester.pumpWidget(page(true));
    await tester.pumpAndSettle();
    expect(paper(), AppTheme.classTime().scaffoldBackgroundColor);
    expect(find.text('寫到一半'), findsOneWidget);
    await tester.pumpWidget(page(false));
    await tester.pumpAndSettle();
    expect(paper(), AppTheme.light().scaffoldBackgroundColor);
    expect(find.text('寫到一半'), findsOneWidget);
  });
}
