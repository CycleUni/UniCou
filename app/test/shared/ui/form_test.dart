import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/forms/duration_field.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/pump.dart';

void main() {
  Widget page(List<Widget> children) => Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: UFormColumn(children: children),
    ),
  );

  final day = DateTime(2026, 9, 1);
  List<Widget> kinds({String? error, String? helper}) => [
    UTextField(key: const ValueKey('text'), label: '標題', error: error, helper: helper),
    UTextField(key: const ValueKey('lines'), label: '標題', error: error, helper: helper, minLines: 1, maxLines: 4),
    USelect<int>(
      key: const ValueKey('select'),
      label: '標題',
      error: error,
      helper: helper,
      value: 1,
      options: const [USelectOption(1, '一')],
      onChanged: (_) {},
    ),
    UDateField(key: const ValueKey('date'), label: '標題', error: error, helper: helper, value: day, onChanged: (_) {}),
    UDateTimeField(key: const ValueKey('datetime'), label: '標題', error: error, helper: helper, value: day, onChanged: (_) {}),
    UTextField(key: const ValueKey('search'), hint: '搜尋', prefixIcon: AppIcons.search, error: error, helper: helper),
    USelect<int>(
      key: const ValueKey('filter'),
      error: error,
      helper: helper,
      value: 1,
      options: const [USelectOption(1, '一')],
      onChanged: (_) {},
    ),
  ];
  const keys = ['text', 'lines', 'select', 'date', 'datetime', 'search', 'filter'];
  Finder inside(String key, Finder what) => find.descendant(of: find.byKey(ValueKey(key)).first, matching: what);
  InputDecoration decoration(WidgetTester tester, String key) =>
      tester.widget<InputDecorator>(inside(key, find.byType(InputDecorator)).first).decoration;

  testWidgets('every kind of field is the same outlined box, as high as a button', (tester) async {
    await pumpApp(tester, page(kinds()));
    final first = decoration(tester, 'text');
    for (final k in keys) {
      final d = decoration(tester, k);
      expect(d.enabledBorder, isA<OutlineInputBorder>(), reason: k);
      expect(d.enabledBorder, first.enabledBorder, reason: k);
      expect(d.focusedBorder, first.focusedBorder, reason: k);
      expect(d.errorBorder, first.errorBorder, reason: k);
      expect(d.disabledBorder, first.disabledBorder, reason: k);
      expect(d.contentPadding, first.contentPadding, reason: k);
      expect(tester.getSize(inside(k, find.byType(InputDecorator)).first).height, closeTo(48, 0.5), reason: k);
    }
  });

  testWidgets('label, helper and error start at one indent, whatever the field', (tester) async {
    for (final error in [null, '必填']) {
      await pumpApp(tester, page(kinds(error: error, helper: '說明')));
      for (final k in keys) {
        final box = tester.getRect(inside(k, find.byType(InputDecorator)).first);
        final below = tester.getRect(inside(k, find.text(error ?? '說明')));
        expect(below.left - box.left, uFieldIndent, reason: k);
        expect(below.top - box.top, closeTo(48 + 4, 1), reason: k);
        if (k == 'search' || k == 'filter') continue;
        final label = tester.getRect(inside(k, find.text('標題')));
        expect(label.left - box.left, closeTo(uFieldIndent, 0.5), reason: k);
        // On the top line, in the room the field keeps for it.
        expect(label.center.dy, closeTo(box.top, 1.5), reason: k);
        expect(label.top, greaterThanOrEqualTo(tester.getRect(find.byKey(ValueKey(k)).first).top), reason: k);
      }
    }
  });

  testWidgets('segmented controls and switches in a form have the label of a field', (tester) async {
    await pumpApp(
      tester,
      page([
        const UTextField(key: ValueKey('text'), label: '標題', helper: '說明'),
        UFieldFrame(
          key: const ValueKey('frame'),
          label: '方式',
          helper: '說明二',
          child: USegmented<int>(
            segments: const [
              USegment(value: 1, label: '一'),
              USegment(value: 2, label: '二'),
            ],
            selected: 1,
            onChanged: (_) {},
          ),
        ),
        USwitchRow(title: const Text('匿名'), value: true, onChanged: (_) {}),
      ]),
    );
    TextStyle style(String text) => tester.renderObject<RenderParagraph>(find.text(text)).text.style!;
    expect(style('方式').fontSize, style('匿名').fontSize);
    expect(style('方式').color, style('匿名').color);
    expect(style('方式').color, style('標題').color);
    expect(style('方式').fontSize, style('標題').fontSize! * 0.75);
    expect(style('說明二').color, style('說明').color);
    final left = tester.getRect(find.text('說明')).left;
    for (final t in ['方式', '說明二', '匿名']) {
      expect(tester.getRect(find.text(t)).left, left, reason: t);
    }
  });

  testWidgets('16 between fields, 24 around a group', (tester) async {
    Widget box(String k) => SizedBox(key: ValueKey(k), height: 10);
    await pumpApp(
      tester,
      page([
        box('a'),
        box('b'),
        UFormGroup(title: '組別', children: [box('c')]),
        box('d'),
      ]),
    );
    double top(String k) => tester.getRect(find.byKey(ValueKey(k))).top;
    double bottom(String k) => tester.getRect(find.byKey(ValueKey(k))).bottom;
    expect(top('b') - bottom('a'), 16);
    expect(tester.getRect(find.byType(UFormGroup)).top - bottom('b'), 24);
    expect(top('d') - bottom('c'), 24);
  });

  testWidgets('the number and the unit of a time limit stand on one line', (tester) async {
    await pumpApp(tester, page([DurationField(id: 'd', label: '作答時間', valueSec: 90, onChanged: (_) {})]));
    final boxes = [for (final e in find.byType(InputDecorator).evaluate()) tester.getRect(find.byElementPredicate((x) => x == e))];
    expect(boxes, hasLength(2));
    expect(boxes[0].top, boxes[1].top);
    expect(boxes[0].bottom, boxes[1].bottom);
  });

  testWidgets('short fields share a line while each has room, and stand under each other where it has not', (tester) async {
    var taps = 0;
    final row = page([
      UFieldRow(
        children: [
          UPickerField(key: const ValueKey('d'), label: '日期', value: '12-30', icon: AppIcons.calendar, onTap: () => taps++),
          const UPickerField(key: ValueKey('t'), label: '時間', value: '09:00', icon: AppIcons.clock, onTap: null),
        ],
      ),
    ]);
    Rect box(String k) => tester.getRect(inside(k, find.byType(InputDecorator)));
    await pumpApp(tester, row);
    expect((box('d').top, box('d').size), (box('t').top, box('t').size));
    await tester.tap(find.byKey(const ValueKey('d')));
    await tester.tap(find.byKey(const ValueKey('t')));
    expect(taps, 1, reason: 'a field without onTap is disabled');
    expect(decoration(tester, 't').enabled, isFalse);
  });

  testWidgets('short fields under each other keep the gap of a form', (tester) async {
    await pumpApp(
      tester,
      page([
        UFieldRow(
          children: [
            for (final k in const ['d', 't']) UPickerField(key: ValueKey(k), label: '日期', value: '1', icon: AppIcons.clock, onTap: () {}),
          ],
        ),
      ]),
      size: const Size(320, 640),
    );
    final d = tester.getRect(find.byKey(const ValueKey('d'))), t = tester.getRect(find.byKey(const ValueKey('t')));
    expect((d.left, d.width, t.top - d.bottom), (t.left, t.width, 16));
  });

  testWidgets('on a phone with text twice as large nothing overflows; the projector has its larger targets', (tester) async {
    await pumpApp(
      tester,
      page([
        ...kinds(helper: '說明'),
        DurationField(id: 'd', label: '一個相當長的欄位名稱，放不進一行', valueSec: 90, onChanged: (_) {}),
        UFormActions(
          children: [
            UButton.quiet(onPressed: () {}, label: const Text('取消')),
            UButton(onPressed: () {}, label: const Text('儲存')),
          ],
        ),
      ]),
      size: const Size(320, 640),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    await pumpApp(tester, Theme(data: AppTheme.projector(), child: page(kinds())));
    for (final k in keys) {
      expect(tester.getSize(inside(k, find.byType(InputDecorator)).first).height, greaterThanOrEqualTo(55.5), reason: k);
    }
  });

  testWidgets('a picker reads its error, and what to choose while it is empty', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(
      tester,
      page([
        UDateField(value: null, label: '開始日期', hint: '選擇日期', error: '必須晚於今天', onChanged: (_) {}),
        USelect<int>(value: null, label: '題型', hint: '選擇題型', error: '必填', options: const [USelectOption(1, '一')], onChanged: (_) {}),
        UDateField(label: '結束日期', helper: '可留空', value: day, valueText: '9/1', onChanged: (_) {}),
      ]),
    );
    expect(find.bySemanticsLabel('開始日期, 選擇日期, 必須晚於今天'), findsOneWidget);
    expect(find.bySemanticsLabel('題型, 選擇題型, 必填'), findsOneWidget);
    expect(find.bySemanticsLabel('結束日期, 9/1, 可留空'), findsOneWidget);
    handle.dispose();
  });
}
