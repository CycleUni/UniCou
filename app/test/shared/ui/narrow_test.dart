import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/live/feedback.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/live/class_feedback.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/action_bar.dart';
import 'package:unicou_app/shared/widgets/empty_view.dart';

import '../../layout/layout_matrix.dart' show loadLayoutFonts;

/// The shared parts that rearrange themselves when a window is narrow or its text large.
void main() {
  setUpAll(loadLayoutFonts);

  Future<void> show(WidgetTester tester, Widget child, {Size size = const Size(390, 844), double text = 1}) {
    tester.view.physicalSize = size * tester.view.devicePixelRatio;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets('a segmented row on a phone drops its icons before it breaks a word', (tester) async {
    Widget row(List<String> labels) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        USegmented<int>(
          segments: [for (final (i, l) in labels.indexed) USegment(value: i, label: l, icon: AppIcons.image)],
          selected: 0,
          onChanged: (_) {},
        ),
      ],
    );
    await show(tester, row(['Question', 'Exam', 'Question set', 'Multiple']));
    expect(find.byType(Icon), findsNothing);
    await show(tester, row(['是', '否']));
    expect(find.byType(Icon), findsWidgets);
  });

  testWidgets('segments keep their labels on one line: equal, then as needed, then sliding to the chosen one', (tester) async {
    int? picked;
    Widget row(List<String> labels, int selected) => SizedBox(
      width: 290,
      child: USegmented<int>(
        expand: true,
        segments: [for (final (i, l) in labels.indexed) USegment(key: ValueKey(i), value: i, label: l)],
        selected: selected,
        onChanged: (v) => picked = v,
      ),
    );
    double width(int i) => tester.getSize(find.byKey(ValueKey(i))).width;
    void oneLine(String label) {
      final p = tester.renderObject<RenderParagraph>(find.text(label));
      expect(p.size.height, lessThan(30), reason: label);
      expect(p.didExceedMaxLines, isFalse, reason: label);
    }

    await show(tester, row(['是', '否'], 0));
    expect(width(0), width(1));

    await show(tester, row(['單題', '考卷', '同儕互評題組'], 0));
    expect(width(2), greaterThan(width(0)));
    expect(tester.getTopRight(find.byKey(const ValueKey(2))).dx, moreOrLessEquals(290, epsilon: 1));
    oneLine('同儕互評題組');

    const long = ['單選題與多選題', '組間同儕互評', '組內同儕互評', '最後一個選項'];
    await show(tester, row(long, 3));
    await tester.pumpAndSettle();
    long.forEach(oneLine);
    expect(tester.getTopRight(find.byKey(const ValueKey(3))).dx, lessThanOrEqualTo(291));
    await tester.drag(find.byType(USegmented<int>), const Offset(400, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(0)));
    expect(picked, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the projected feedback labels keep their words whole', (tester) async {
    await show(
      tester,
      Localizations(
        locale: const Locale('en'),
        delegates: AppLocalizations.localizationsDelegates,
        child: const FeedbackRows(feedback: LiveFeedback(open: true), big: true),
      ),
      size: const Size(1440, 900),
    );
    await tester.pumpAndSettle();
    final p = tester.renderObject<RenderParagraph>(find.text('Not clear'));
    expect(p.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 9)), hasLength(1));
  });

  testWidgets('four secondary actions go two to a row on a phone', (tester) async {
    await show(tester, ActionBar(secondary: [for (var i = 0; i < 4; i++) SizedBox(key: ValueKey(i), width: 100, height: 40)]));
    double y(int i) => tester.getTopLeft(find.byKey(ValueKey(i))).dy;
    expect(y(0), y(1));
    expect(y(2), greaterThan(y(1)));
  });

  testWidgets('a text and its action share a line, and stack when the text is large', (tester) async {
    const row = UTextAction(
      text: Text('Attachments'),
      action: SizedBox(key: ValueKey('act'), width: 120, height: 40),
    );
    await show(tester, row);
    expect(tester.getTopLeft(find.byKey(const ValueKey('act'))).dy, lessThan(tester.getBottomLeft(find.text('Attachments')).dy));
    await show(tester, row, text: 2);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('act'))).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('Attachments')).dy),
    );
  });

  testWidgets('a head and its list are one scroll: the wheel over the head moves both', (tester) async {
    await show(
      tester,
      UHeadBody(
        head: const SizedBox(key: ValueKey('head'), height: 900),
        slivers: [SliverList.builder(itemCount: 40, itemBuilder: (_, i) => SizedBox(height: 50, child: Text('row $i')))],
      ),
      size: const Size(320, 568),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(Scrollable), findsOneWidget);
    await tester.sendEventToBinding(const PointerScrollEvent(position: Offset(100, 100), scrollDelta: Offset(0, 800)));
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(const ValueKey('head'))).dy, -800);
    expect(tester.getTopLeft(find.text('row 0')).dy, 100);
  });

  testWidgets('what is no list fills the window under a head, and is not cut off under one taller than it', (tester) async {
    Widget page(double head) => UHeadBody(
      head: SizedBox(height: head),
      slivers: const [
        UFillSliver(
          child: Center(child: SizedBox(key: ValueKey('body'), height: 80)),
        ),
      ],
    );
    await show(tester, page(168), size: const Size(320, 568));
    expect(tester.getCenter(find.byKey(const ValueKey('body'))).dy, 168 + 200);
    expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.maxScrollExtent, 0);
    await show(tester, page(900), size: const Size(320, 568));
    expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.maxScrollExtent, 900 + 80 - 568);
  });

  testWidgets('the last row can be scrolled clear of what lies over the bottom of the page', (tester) async {
    await show(
      tester,
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(bottom: 90)),
          child: UHeadBody(
            width: PageWidth.reading,
            slivers: [SliverList.builder(itemCount: 40, itemBuilder: (_, i) => SizedBox(height: 50, child: Text('row $i')))],
          ),
        ),
      ),
      size: const Size(1000, 568),
    );
    final position = tester.state<ScrollableState>(find.byType(Scrollable)).position;
    for (var i = 0; i < 3; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    final last = tester.getRect(find.ancestor(of: find.text('row 39'), matching: find.byType(SizedBox)).first);
    expect(last.bottom, 568 - 90);
    // Centred, and the empty sides scroll as well.
    expect((last.left, last.right), (124, 876));
    expect(tester.getSize(find.byType(Scrollable)).width, 1000);
  });

  testWidgets('an empty view scrolls by itself only outside a list', (tester) async {
    const empty = EmptyView(message: 'Nothing here');
    await show(tester, empty);
    expect(find.byType(Scrollable), findsOneWidget);
    await show(tester, ListView(children: const [empty]));
    expect(find.byType(Scrollable), findsOneWidget);
  });

  testWidgets('the explanation of a switch is never cut off', (tester) async {
    const long =
        'Students see their own answer, the correct answer and the score as soon as the exam closes, and get a notification about it.';
    await show(tester, USwitchRow(title: const Text('Show'), subtitle: const Text(long), value: true, onChanged: (_) {}));
    final p = tester.renderObject<RenderParagraph>(find.text(long));
    expect(p.didExceedMaxLines, isFalse);
  });

  test('a count after a heading uses the brackets of the language', () {
    expect(lookupAppLocalizations(const Locale('zh')).labelWithNote('留言', '2'), '留言（2）');
    expect(lookupAppLocalizations(const Locale('en')).labelWithNote('Replies', '2'), 'Replies (2)');
  });
}
