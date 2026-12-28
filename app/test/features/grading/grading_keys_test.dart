import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../a11y/accessibility_test.dart' show expectAccessible;
import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';
import 'grading_test.dart' show staffApi, tapKey;

Finder _byKey(String key) => find.byKey(ValueKey(key));

EditableText _field(WidgetTester tester, String id) =>
    tester.widget<EditableText>(find.descendant(of: _byKey('grade-$id'), matching: find.byType(EditableText)));

/// The score that has the focus ('' when none has).
String _focused(WidgetTester tester) {
  for (final e in find.byType(UTextField).evaluate()) {
    final key = e.widget.key;
    if (key is! ValueKey<String> || !key.value.startsWith('grade-')) continue;
    if (_field(tester, key.value.substring(6)).focusNode.hasFocus) return key.value.substring(6);
  }
  return '';
}

bool _hasFocus(WidgetTester tester, String key) {
  final at = FocusManager.instance.primaryFocus?.context;
  if (at == null) return false;
  var inside = false;
  at.visitAncestorElements((e) {
    inside = e.widget.key == ValueKey(key);
    return !inside;
  });
  return inside;
}

Future<void> _enter(WidgetTester tester, {bool shift = false}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, {bool shift = false}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

Future<void> _ctrlS(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

/// [n] students r0.. of one written item; [bulks] collects what is saved.
Future<FakeApi> _open(
  WidgetTester tester,
  int n, {
  List<Map<String, dynamic>>? bulks,
  Future<FakeResponse?> Function()? reply,
  Size size = const Size(1280, 900),
  double? score,
  String? Function(int i)? text,
}) async {
  final api = await staffApi({
    'GET /activities/q1/responses': (o) async => json({
      'source': 'd1',
      'phase': 'closed',
      'anonymous': false,
      'results': [
        for (var i = 0; i < n; i++)
          gradeRow(
            'r$i',
            user: 's$i',
            name: '學生$i',
            text: text == null ? '答案 $i' : text(i),
            score: score,
            rev: score == null ? 0 : 1,
            graded: score != null,
          ),
      ],
      'next_cursor': null,
    }),
    'POST /activities/q1/grades:bulk': (o) async {
      final body = bodyOf(o);
      bulks?.add(body);
      final special = await reply?.call();
      if (special != null) return special;
      final grades = [for (final g in body['grades'] as List<dynamic>) Map<String, dynamic>.from(g as Map)];
      return json({
        'item_id': 'i2',
        'points': 5,
        'updated': grades.length,
        'results': [
          for (final g in grades)
            {
              'response_id': g['response_id'],
              'item_id': 'i2',
              'user_id': 's',
              'submission_id': 'sub',
              'score': g['score'],
              'graded_by': 'u1',
              'graded_at': 1,
              'grade_rev': 1,
            },
        ],
        'conflicts': <Object>[],
      });
    },
  });
  await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: size);
  return api;
}

Finder get _list => find.descendant(of: _byKey('grading-list'), matching: find.byType(Scrollable)).first;

void main() {
  testWidgets('Enter goes to the next score and selects it, Shift+Enter back, the last one to Save', (tester) async {
    final bulks = <Map<String, dynamic>>[];
    await _open(tester, 3, bulks: bulks, score: 2, size: const Size(1280, 1400));
    await tester.enterText(_byKey('grade-r0'), '3');
    await _enter(tester);
    expect(_focused(tester), 'r1');
    expect(_field(tester, 'r1').controller.selection, const TextSelection(baseOffset: 0, extentOffset: 1));
    await _enter(tester, shift: true);
    expect(_focused(tester), 'r0');
    // Nothing before the first one.
    await _enter(tester, shift: true);
    expect(_focused(tester), 'r0');
    await _enter(tester);
    await _enter(tester);
    expect(_focused(tester), 'r2');
    await _enter(tester);
    expect(_hasFocus(tester, 'grading-save'), isTrue);
    expect(bulks, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(bulks, hasLength(1));
  });

  testWidgets('Enter that belongs to an input method being composed stays in the field', (tester) async {
    await _open(tester, 2);
    await tester.showKeyboard(_byKey('grade-r0'));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: '3', selection: TextSelection.collapsed(offset: 1), composing: TextRange(start: 0, end: 1)),
    );
    await _enter(tester);
    expect(_focused(tester), 'r0');
    await _tab(tester);
    expect(_focused(tester), 'r0');
  });

  testWidgets('holding Enter is not many Enters', (tester) async {
    await _open(tester, 2);
    await tester.showKeyboard(_byKey('grade-r0'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter), isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
  });

  testWidgets('Tab goes from score to score; the arrows reach "full marks" and come back', (tester) async {
    await _open(tester, 3, size: const Size(1280, 1400));
    await tester.enterText(_byKey('grade-r0'), '3');
    await _tab(tester);
    expect(_focused(tester), 'r1');
    await _tab(tester, shift: true);
    expect(_focused(tester), 'r0');
    // All of it is selected: the first press only puts the cursor at the end, as in any field.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_focused(tester), 'r0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_hasFocus(tester, 'grade-full-r0'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(_focused(tester), 'r0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_field(tester, 'r0').controller.text, '5');
    // Back in the score, so that Enter goes on.
    expect(_focused(tester), 'r0');
    await _tab(tester);
    await _tab(tester);
    await _tab(tester);
    expect(_hasFocus(tester, 'grading-save'), isTrue);
    await _tab(tester, shift: true);
    expect(_focused(tester), 'r2');
  });

  testWidgets('Ctrl+S saves as the button does, once, and the cursor stays; nothing to save sends nothing', (tester) async {
    final bulks = <Map<String, dynamic>>[];
    final answer = Completer<FakeResponse?>();
    await _open(tester, 2, bulks: bulks, reply: () => answer.future);
    await _ctrlS(tester);
    await tester.pumpAndSettle();
    expect(bulks, isEmpty);
    await tester.enterText(_byKey('grade-r0'), '3');
    await _ctrlS(tester);
    await _ctrlS(tester);
    await tester.pump();
    await _ctrlS(tester);
    await tester.pump();
    answer.complete(null);
    await tester.pumpAndSettle();
    expect(bulks.single['grades'], [
      {'response_id': 'r0', 'score': 3.0, 'rev': 0},
    ]);
    expect(_focused(tester), 'r0');
    expect(find.text('已儲存 1 筆分數'), findsOneWidget);
  });

  testWidgets('Save stands under the column on a wide window; a phone keeps it at its edge', (tester) async {
    await _open(tester, 2, size: const Size(1920, 1080));
    final row = tester.getRect(_byKey('grade-row-r0'));
    expect(row.width, 960 - 32); // the column of one exam's pages (PageColumn.wide)
    expect(tester.getRect(_byKey('grading-save')).right, row.right);
    tester.view.physicalSize = const Size(390, 844) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    expect(tester.getRect(_byKey('grading-save')).right, 390 - 16);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a keystroke rebuilds neither the page nor any row, and the Save button still counts', (tester) async {
    await _open(tester, 5, size: const Size(1280, 1400));
    await tester.enterText(_byKey('grade-r0'), '1');
    await tester.pumpAndSettle();
    final rebuilt = <String>{};
    debugOnRebuildDirtyWidget = (e, _) => rebuilt.add(e.widget.key is ValueKey<String> ? '${e.widget.key}' : '${e.widget.runtimeType}');
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.enterText(_byKey('grade-r1'), '4');
    await tester.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    expect(rebuilt, isNot(contains('GradingPage')));
    expect(rebuilt, isNot(contains('UPage')));
    expect(rebuilt.where((k) => k.contains('grade-row-')), isEmpty);
    expect(find.text('儲存 2 筆'), findsOneWidget);
  });

  group('120 students', () {
    testWidgets('rows are built as they are needed; an edit scrolled away is kept and saved', (tester) async {
      final bulks = <Map<String, dynamic>>[];
      await _open(tester, 120, bulks: bulks);
      expect(find.byWidgetPredicate((w) => w is UTextField).evaluate().length, lessThan(30));
      await tester.enterText(_byKey('grade-r0'), '3');
      await tester.enterText(_byKey('grade-r1'), '4');
      await tester.scrollUntilVisible(_byKey('grade-r119'), 1500, scrollable: _list, maxScrolls: 100);
      await tester.pumpAndSettle();
      await tester.enterText(_byKey('grade-r119'), '2');
      await tester.pumpAndSettle();
      expect(_byKey('grade-r0'), findsNothing);
      await tapKey(tester, 'grading-save');
      expect(bulks.single['grades'], [
        {'response_id': 'r0', 'score': 3.0, 'rev': 0},
        {'response_id': 'r1', 'score': 4.0, 'rev': 0},
        {'response_id': 'r119', 'score': 2.0, 'rev': 0},
      ]);
    });

    for (final far in ['button', 'keys']) {
      testWidgets('Save goes to an invalid score that is off screen instead of saving ($far)', (tester) async {
        final bulks = <Map<String, dynamic>>[];
        await _open(tester, 120, bulks: bulks);
        await tester.enterText(_byKey('grade-r0'), '99');
        await tester.scrollUntilVisible(_byKey('grade-r119'), 1500, scrollable: _list, maxScrolls: 100);
        await tester.pumpAndSettle();
        await tester.enterText(_byKey('grade-r119'), '2');
        await tester.pumpAndSettle();
        expect(_byKey('grade-r0'), findsNothing);
        if (far == 'button') {
          await tapKey(tester, 'grading-save');
        } else {
          await _ctrlS(tester);
          await tester.pumpAndSettle();
        }
        expect(bulks, isEmpty);
        expect(_focused(tester), 'r0');
        expect(find.text('分數不能超過配分').hitTestable(), findsOneWidget);
      });
    }

    testWidgets('a score the server refuses is brought back into view', (tester) async {
      await _open(
        tester,
        120,
        reply: () async => FakeResponse.error(
          422,
          'common.errValidation',
          extra: {
            'fields': {'grades.0.score': 'exam.validation.scoreRange'},
          },
        ),
      );
      await tester.enterText(_byKey('grade-r0'), '3');
      await tester.scrollUntilVisible(_byKey('grade-r119'), 1500, scrollable: _list, maxScrolls: 100);
      await tester.enterText(_byKey('grade-r119'), '2');
      await tester.pumpAndSettle();
      await tapKey(tester, 'grading-save');
      expect(_focused(tester), 'r0');
    });

    testWidgets('Enter runs down the whole class, each score in view', (tester) async {
      await _open(tester, 120);
      await tester.showKeyboard(_byKey('grade-r0'));
      for (var i = 1; i < 120; i++) {
        await _enter(tester);
        expect(_focused(tester), 'r$i');
        expect(_byKey('grade-r$i').hitTestable(), findsOneWidget);
      }
      // Scrolled away from by hand: Enter still goes to the one after.
      await tester.drag(_list, const Offset(0, 6000));
      await tester.pumpAndSettle();
      await _enter(tester, shift: true);
      expect(_focused(tester), 'r118');
      expect(_byKey('grade-r118').hitTestable(), findsOneWidget);
    });
  });

  testWidgets('in groups of similar answers Enter follows the scores on screen; Save opens up a hidden invalid one', (tester) async {
    final bulks = <Map<String, dynamic>>[];
    await _open(tester, 5, bulks: bulks, size: const Size(1280, 2400), text: (i) => i < 3 ? '植物行光合作用製造養分' : ['我不知道耶', '海水蒸發後變成雲'][i - 3]);
    await tester.enterText(_byKey('grade-r1'), '99');
    await tapKey(tester, 'grading-grouped');
    await tester.showKeyboard(_byKey('grade-r3'));
    await _enter(tester);
    expect(_focused(tester), 'r4');
    await _enter(tester, shift: true);
    expect(_focused(tester), 'r3');
    expect(_byKey('grade-r1'), findsNothing); // in a closed group
    await tapKey(tester, 'grading-save');
    expect(bulks, isEmpty);
    expect(_focused(tester), 'r1');
  });

  for (final size in [const Size(390, 844), const Size(1280, 900)]) {
    testWidgets('the page meets the accessibility guidelines; "full marks" names its student (${size.width.toInt()})', (tester) async {
      final handle = tester.ensureSemantics();
      // Photo-less, wordless answers: the text of an answer can be selected by holding it, which the guideline reads as a small
      // button.
      await _open(tester, 3, size: size, text: (_) => null);
      await tester.enterText(_byKey('grade-r0'), '3');
      await tester.pumpAndSettle();
      await expectAccessible(tester);
      expect(tester.getSemantics(_byKey('grade-full-r0')), isSemantics(isButton: true, hasTapAction: true, isFocusable: true));
      expect(find.bySemanticsLabel(RegExp('學生0\n設定為滿分')), findsOneWidget);
      handle.dispose();
    });
  }
}
