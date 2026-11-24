import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/core/theme/app_colors.dart';
import 'package:unicou_app/core/theme/tokens.dart';
import 'package:unicou_app/shared/paper/paper.dart';

Widget host(Widget child, {ThemeData? theme, double width = 320, bool disableAnimations = false}) => MaterialApp(
  theme: theme ?? AppTheme.light(),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: disableAnimations),
    child: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, child: child),
      ),
    ),
  ),
);

Iterable<T> painters<T extends CustomPainter>(WidgetTester tester) =>
    tester.widgetList<CustomPaint>(find.byType(CustomPaint)).expand((p) => [p.painter, p.foregroundPainter]).whereType<T>();

void main() {
  group('RuledPaper', () {
    test('rules every lineHeight, none beyond the bottom, no gradient shader', () {
      const p = RuledPaperPainter(lineColor: Colors.black, lineHeight: 18);
      expect(p.rulePositions(60), [17.5, 35.5, 53.5]);
      expect(const RuledPaperPainter(lineColor: Colors.black, lineHeight: 10, topInset: 5).rulePositions(30), [14.5, 24.5]);
      expect(p.shouldRepaint(const RuledPaperPainter(lineColor: Colors.black, lineHeight: 20)), isTrue);
      expect(p.shouldRepaint(const RuledPaperPainter(lineColor: Colors.black, lineHeight: 18)), isFalse);
    });

    testWidgets('uses card ground, theme rule colour and shows its child', (tester) async {
      await tester.pumpWidget(host(const RuledPaper(child: SizedBox(height: 80, child: Text('hi')))));
      expect(find.text('hi'), findsOneWidget);
      final p = painters<RuledPaperPainter>(tester).single;
      expect(p.lineColor, AppTokens.light.rule);
      expect(p.lineHeight, 18);
      final box = tester.widget<ColoredBox>(find.descendant(of: find.byType(RuledPaper), matching: find.byType(ColoredBox)).first);
      expect(box.color, AppTokens.light.card);
    });

    testWidgets('projector: 2px, faint rules rather than white', (tester) async {
      await tester.pumpWidget(host(const RuledPaper(child: SizedBox(height: 40)), theme: AppTheme.projector()));
      final p = painters<RuledPaperPainter>(tester).single;
      expect(p.strokeWidth, 2);
      expect(p.lineColor, AppTokens.projector.rule);
    });
  });

  group('CourseCover', () {
    testWidgets('title, subtitle, footer, tap; height follows content', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          CourseCover(
            title: '資料結構',
            subtitle: 'CS201 · 工程二館 301',
            spine: courseHues[0].spine,
            footer: const PaperTag('進行中', variant: PaperTagVariant.brick),
            onTap: () => taps++,
          ),
        ),
      );
      expect(find.text('資料結構'), findsOneWidget);
      expect(find.text('CS201 · 工程二館 301'), findsOneWidget);
      expect(find.text('進行中'), findsOneWidget);
      final withFooter = tester.getSize(find.byType(CourseCover)).height;
      expect(tester.getSize(find.byType(CourseCover)).width, 320);
      await tester.tap(find.byType(CourseCover));
      expect(taps, 1);

      await tester.pumpWidget(host(CourseCover(title: '資料結構', spine: courseHues[0].spine)));
      expect(tester.getSize(find.byType(CourseCover)).height, lessThan(withFooter));
      // No gradient, no shadow anywhere in the cover.
      expect(
        find.byWidgetPredicate(
          (w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).gradient != null,
        ),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).boxShadow != null,
        ),
        findsNothing,
      );
    });

    testWidgets('title is serif 20 between two 1px ink rules', (tester) async {
      await tester.pumpWidget(host(CourseCover(title: '微積分', spine: courseHues[2].spine)));
      final style = tester.widget<Text>(find.text('微積分')).style!;
      expect(style.fontFamily, 'NotoSerifTC');
      expect(style.fontSize, 20);
      final deco = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((d) => d.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((d) => d.border is Border && (d.border! as Border).top.color == AppTokens.light.ink);
      final b = deco.border! as Border;
      expect(b.top.width, 1);
      expect(b.bottom.width, 1);
      expect(b.bottom.color, AppTokens.light.ink);
    });

    testWidgets('spine uses the course colour, 10 wide; archived goes grey', (tester) async {
      final spine = courseHues[4].spine;
      await tester.pumpWidget(host(CourseCover(title: 'A', spine: spine)));
      expect(painters<SpinePainter>(tester).single.color, spine);
      expect(tester.getSize(find.byWidgetPredicate((w) => w is SizedBox && w.width == CourseCover.spineWidth)).width, 10);

      await tester.pumpWidget(host(CourseCover(title: 'A', spine: spine, archived: true)));
      expect(painters<SpinePainter>(tester).single.color, AppTokens.light.lineStrong);
      expect(tester.widget<Text>(find.text('A')).style!.color, AppTokens.light.muted);
    });

    testWidgets('renders in dark and projector themes', (tester) async {
      for (final t in [AppTheme.dark(), AppTheme.projector()]) {
        await tester.pumpWidget(
          host(
            CourseCover(title: '線性代數', subtitle: 'MA101', spine: courseHues[1].spineDark),
            theme: t,
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('線性代數'), findsOneWidget);
      }
    });
  });

  group('PaperTag', () {
    testWidgets('square 2px radius, 1px frame, 4 variants use theme tokens', (tester) async {
      final c = AppColors.light;
      final frames = {
        PaperTagVariant.normal: c.ink,
        PaperTagVariant.brick: c.brick,
        PaperTagVariant.success: c.success,
        PaperTagVariant.muted: c.lineStrong,
      };
      for (final e in frames.entries) {
        await tester.pumpWidget(
          host(
            Align(
              alignment: Alignment.topLeft,
              child: PaperTag('標籤', variant: e.key),
            ),
          ),
        );
        final deco =
            tester.widget<DecoratedBox>(find.descendant(of: find.byType(PaperTag), matching: find.byType(DecoratedBox)).first).decoration
                as BoxDecoration;
        expect(deco.color, c.paper);
        expect(deco.borderRadius, BorderRadius.circular(2));
        expect((deco.border! as Border).top.color, e.value);
        expect((deco.border! as Border).top.width, 1);
        final size = tester.widget<Text>(find.text('標籤')).style!.fontSize!;
        expect(size, inInclusiveRange(11, 12));
      }
    });

    testWidgets('optional icon', (tester) async {
      await tester.pumpWidget(host(const PaperTag('x', icon: Icons.check)));
      expect(find.byIcon(Icons.check), findsOneWidget);
    });
  });

  group('SectionHeading', () {
    testWidgets('serif title, 22x2 accent rule, trailing action', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        host(
          SectionHeading(
            '今日課程',
            action: TextButton(onPressed: () => tapped = true, child: const Text('全部')),
          ),
        ),
      );
      final style = tester.widget<Text>(find.text('今日課程')).style!;
      expect(style.fontFamily, 'NotoSerifTC');
      final bar = find.byWidgetPredicate((w) => w is SizedBox && w.width == 22 && w.height == 2);
      expect(bar, findsOneWidget);
      expect(tester.widget<ColoredBox>(find.descendant(of: bar, matching: find.byType(ColoredBox))).color, AppTokens.light.accent);
      await tester.tap(find.text('全部'));
      expect(tapped, isTrue);
      expect(tester.getSemantics(find.text('今日課程')).flagsCollection.isHeader, isTrue);
    });
  });

  group('CourseSpine / RuleDivider', () {
    testWidgets('CourseSpine is 5 wide and stretches inside IntrinsicHeight', (tester) async {
      await tester.pumpWidget(
        host(
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CourseSpine(color: courseHues[3].spine, showLine: true),
                const Expanded(child: SizedBox(height: 64)),
              ],
            ),
          ),
        ),
      );
      final size = tester.getSize(find.byType(CourseSpine));
      expect(size.width, 5);
      expect(size.height, 64);
      expect(painters<SpinePainter>(tester).single.showLine, isTrue);
    });

    testWidgets('RuleDivider: 1px line / lineStrong, 2px in projector', (tester) async {
      await tester.pumpWidget(host(const Column(children: [RuleDivider(), RuleDivider(strong: true)])));
      final boxes = tester
          .widgetList<ColoredBox>(find.descendant(of: find.byType(RuleDivider), matching: find.byType(ColoredBox)))
          .toList();
      expect(boxes[0].color, AppTokens.light.line);
      expect(boxes[1].color, AppTokens.light.lineStrong);
      expect(tester.getSize(find.byType(RuleDivider).first).height, 1);
      await tester.pumpWidget(host(const RuleDivider(), theme: AppTheme.projector()));
      await tester.pumpAndSettle(); // theme change animates
      expect(tester.getSize(find.byType(RuleDivider)).height, 2);
    });
  });

  group('StampMark', () {
    double opacity(WidgetTester t) =>
        t.widget<Opacity>(find.descendant(of: find.byType(StampMark), matching: find.byType(Opacity))).opacity;
    double scale(WidgetTester t) => t
        .widget<Transform>(find.descendant(of: find.byType(StampMark), matching: find.byType(Transform)).first)
        .transform
        .getMaxScaleOnAxis();

    testWidgets('lands: scale 1.15 -> 1.0 and fade in over 200 ms', (tester) async {
      await tester.pumpWidget(host(const StampMark('已簽到', subtitle: '09:02')));
      expect(opacity(tester), 0);
      expect(scale(tester), closeTo(1.15, 0.001));
      await tester.pump(const Duration(milliseconds: 100));
      expect(opacity(tester), inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 150));
      expect(opacity(tester), 1);
      expect(scale(tester), closeTo(1.0, 0.001));
      expect(find.text('已簽到'), findsOneWidget);
      expect(find.text('09:02'), findsOneWidget);
    });

    testWidgets('disableAnimations: shown immediately', (tester) async {
      await tester.pumpWidget(host(const StampMark('已簽到'), disableAnimations: true));
      expect(opacity(tester), 1);
      expect(scale(tester), closeTo(1.0, 0.001));
    });

    testWidgets('square, brick 3px frame, tilted -6 degrees, serif text', (tester) async {
      await tester.pumpWidget(host(const Align(alignment: Alignment.topLeft, child: StampMark('蓋章', size: 100, animate: false))));
      final box = tester.getSize(find.byWidgetPredicate((w) => w is SizedBox && w.width == 100 && w.height == 100));
      expect(box, const Size(100, 100));
      final rot = tester
          .widgetList<Transform>(find.descendant(of: find.byType(StampMark), matching: find.byType(Transform)))
          .map((t) => t.transform.entry(0, 1))
          .where((v) => v != 0);
      expect(rot.single, closeTo(-math.sin(-6 * math.pi / 180), 1e-6));
      final deco =
          tester.widgetList<DecoratedBox>(find.descendant(of: find.byType(StampMark), matching: find.byType(DecoratedBox))).first.decoration
              as BoxDecoration;
      expect((deco.border! as Border).top.width, 3);
      expect((deco.border! as Border).top.color, AppTokens.light.brick);
      final style = tester.widget<Text>(find.text('蓋章')).style!;
      expect(style.fontFamily, 'NotoSerifTC');
      expect(style.color, AppTokens.light.brick);
    });
  });

  group('RedPenCircle', () {
    test('ring overshoots but does not close', () {
      const p = RedPenCirclePainter(color: Colors.red);
      final pts = p.points(const Size(100, 60));
      expect((pts.first - pts.last).distance, greaterThan(p.strokeWidth * 2));
      // Stays around the box.
      for (final o in pts) {
        expect(o.dx, inInclusiveRange(-4, 104));
        expect(o.dy, inInclusiveRange(-4, 64));
      }
    });

    testWidgets('wraps the child, brick pen, bigger than the child', (tester) async {
      await tester.pumpWidget(
        host(
          const Align(
            alignment: Alignment.topLeft,
            child: RedPenCircle(child: Text('B')),
          ),
        ),
      );
      expect(find.text('B'), findsOneWidget);
      final p = painters<RedPenCirclePainter>(tester).single;
      expect(p.color, AppTokens.light.brick);
      expect(tester.getSize(find.byType(RedPenCircle)).width, greaterThan(tester.getSize(find.text('B')).width + 20));
    });
  });
}
