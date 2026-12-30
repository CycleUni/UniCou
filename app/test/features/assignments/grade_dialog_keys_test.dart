import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../a11y/accessibility_test.dart' show expectAccessible;
import '../../helpers/fake_api.dart';
import 'assignments_test.dart' show hwJson, past, staffApi, subJson;

const _score = ValueKey('hw-grade-score');
const _feedback = ValueKey('hw-grade-feedback');

Map<String, Object?> _sub(String uid, int seat, List<(String, String)> files, {num? score}) => {
  ...subJson(uid, seat, fileId: files.isEmpty ? 'none' : files.first.$1, score: score, gradedAt: score == null ? null : past),
  if (files.isEmpty) 'file_id': null,
  'files': [
    for (final (id, name) in files) {'file_id': id, 'file_name': name, 'size_bytes': 2048},
  ],
};

EditableText _editable(WidgetTester tester, Key key) =>
    tester.widget<EditableText>(find.descendant(of: find.byKey(key), matching: find.byType(EditableText)));

void _expectReady(WidgetTester tester, Key key, String text) {
  final e = _editable(tester, key);
  expect(e.focusNode.hasFocus, isTrue);
  expect(e.controller.text, text);
  expect(e.controller.selection, TextSelection(baseOffset: 0, extentOffset: text.length));
}

/// What the platform sends for Enter in the focused field.
Future<void> _enter(WidgetTester tester) async {
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<void> _ctrlSNoWait(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

Future<void> _ctrlS(WidgetTester tester) async {
  await _ctrlSNoWait(tester);
  await tester.pumpAndSettle();
}

/// The dialog open on the first of three students; [grades] collects what is saved, [reply] may answer instead.
Future<FakeApi> _open(
  WidgetTester tester, {
  required List<(String, Map<String, dynamic>)> grades,
  Future<FakeResponse?> Function(String uid)? reply,
  Size size = const Size(1280, 900),
  num? maxScore = 10,
}) async {
  final api = await staffApi(
    {
      'GET /assignments/h1/submissions': (o) async => json({
        'results': [
          _sub('u1', 1, [('f1', 'a.pdf'), ('f2', 'b.png')]),
          _sub('u2', 2, [('f3', 'c.docx')], score: 7),
          _sub('u3', 3, const []),
        ],
        'next_cursor': null,
      }),
      for (final u in ['u1', 'u2', 'u3'])
        'PUT /assignments/h1/submissions/$u/grade': (o) async {
          grades.add((u, bodyOf(o)));
          return await reply?.call(u) ??
              json({'user_id': u, 'score': bodyOf(o)['score'], 'feedback': bodyOf(o)['feedback'], 'graded_at': past});
        },
      for (final f in ['f1', 'f2', 'f3']) ...{
        'POST /uploads/$f/download-url': (o) async => json({'url': '/api/v1/files/$f?t=dl', 'expires_in': 300}),
        'GET /files/$f?t=dl': (o) async => const FakeResponse(200, null, {}, [1, 2, 3]),
      },
    },
    list: [hwJson('h1', maxScore: maxScore)],
  );
  await bootApp(tester, api, location: '/courses/c1/assignments/h1', size: size);
  await tester.tap(find.byKey(const ValueKey('sub-grade-u1')));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  for (final size in [const Size(390, 844), const Size(1280, 900)]) {
    testWidgets('the files are listed and open without losing what was typed; next shows the next ones (${size.width.toInt()})', (
      tester,
    ) async {
      final api = await _open(tester, grades: [], size: size);
      final dialog = find.byType(UDialog);
      expect(find.descendant(of: dialog, matching: find.textContaining('a.pdf')), findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.textContaining('b.png')), findsOneWidget);
      await tester.enterText(find.byKey(_score), '8');
      await tester.enterText(find.byKey(_feedback), '很好');
      await tester.tap(find.byKey(const ValueKey('hw-grade-open-f2')));
      await tester.pumpAndSettle();
      expect(api.saved.single.name, 'b.png');
      expect(_editable(tester, _score).controller.text, '8');
      expect(_editable(tester, _feedback).controller.text, '很好');

      await tester.tap(find.byKey(const ValueKey('hw-grade-save-next')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-grade-open-f1')), findsNothing);
      expect(find.byKey(const ValueKey('hw-grade-open-f3')), findsOneWidget);
      _expectReady(tester, _score, '7');
      await tester.tap(find.byKey(const ValueKey('hw-grade-save-next')));
      await tester.pumpAndSettle();
      expect(find.text('此作業沒有附加檔案或連結'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Enter saves and goes on, with the next score selected; on the last student it saves and closes', (tester) async {
    final grades = <(String, Map<String, dynamic>)>[];
    await _open(tester, grades: grades);
    await tester.enterText(find.byKey(_score), '8');
    await _enter(tester);
    expect(grades.single.$1, 'u1');
    expect(grades.single.$2['score'], 8);
    _expectReady(tester, _score, '7');
    await _enter(tester);
    _expectReady(tester, _score, '');
    await tester.enterText(find.byKey(_score), '5');
    await _enter(tester);
    expect([for (final g in grades) (g.$1, g.$2['score'])], [('u1', 8), ('u2', 7), ('u3', 5)]);
    expect(find.byKey(_score), findsNothing);
  });

  testWidgets('Enter that belongs to an input method being composed saves nothing', (tester) async {
    final grades = <(String, Map<String, dynamic>)>[];
    await _open(tester, grades: grades);
    await tester.showKeyboard(find.byKey(_score));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: '8', selection: TextSelection.collapsed(offset: 1), composing: TextRange(start: 0, end: 1)),
    );
    await _enter(tester);
    expect(grades, isEmpty);
    expect(_editable(tester, _score).focusNode.hasFocus, isTrue);
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: '8', selection: TextSelection.collapsed(offset: 1)));
    await _enter(tester);
    expect(grades, hasLength(1));
  });

  testWidgets('a score that is not valid, and one the server refuses, keep the dialog and the focus', (tester) async {
    final grades = <(String, Map<String, dynamic>)>[];
    await _open(tester, grades: grades, reply: (_) async => FakeResponse.error(409, 'hw.errNotSubmitted'));
    await tester.enterText(find.byKey(_score), '11');
    await _enter(tester);
    expect(grades, isEmpty);
    expect(_editable(tester, _score).focusNode.hasFocus, isTrue);
    await tester.enterText(find.byKey(_score), '8');
    await _enter(tester);
    expect(grades, hasLength(1));
    expect(find.text('學生尚未繳交，無法批改'), findsOneWidget);
    expect(find.byKey(const ValueKey('hw-grade-open-f1')), findsOneWidget);
    _expectReady(tester, _score, '8');
  });

  testWidgets('Enter and Ctrl+S while a save runs do not save again', (tester) async {
    final grades = <(String, Map<String, dynamic>)>[];
    final answer = Completer<FakeResponse?>();
    await _open(tester, grades: grades, reply: (_) => answer.future);
    await tester.enterText(find.byKey(_score), '8');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await pumpFrames(tester);
    expect(grades, hasLength(1));
    answer.complete(null);
    await tester.pumpAndSettle();
    expect(grades, hasLength(1));
    _expectReady(tester, _score, '7');
  });

  testWidgets('an Enter while the dialog closes neither saves again nor leaves the page', (tester) async {
    final grades = <(String, Map<String, dynamic>)>[];
    await _open(tester, grades: grades);
    await _enter(tester);
    await _enter(tester);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    for (var i = 0; i < 40 && find.byKey(_score).evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      await _ctrlSNoWait(tester);
    }
    await tester.pumpAndSettle();
    expect(grades, hasLength(3));
    expect(find.byKey(const ValueKey('sub-u1')), findsOneWidget);
  });

  testWidgets('in the comment Enter is a new line; Ctrl+S saves and closes', (tester) async {
    final grades = <(String, Map<String, dynamic>)>[];
    await _open(tester, grades: grades);
    await tester.enterText(find.byKey(_score), '9');
    await tester.enterText(find.byKey(_feedback), '一');
    expect(_editable(tester, _feedback).keyboardType, TextInputType.multiline);
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await tester.pumpAndSettle();
    expect(grades, isEmpty);
    await _ctrlS(tester);
    expect(grades.single.$2, {'score': 9.0, 'feedback': '一', 'version': 2});
    expect(find.byKey(_score), findsNothing);
  });

  testWidgets('a refused Ctrl+S puts the cursor back in the comment', (tester) async {
    await _open(tester, grades: [], reply: (_) async => FakeResponse.error(409, 'hw.errNotSubmitted'));
    await tester.enterText(find.byKey(_feedback), '一');
    await _ctrlS(tester);
    expect(find.text('學生尚未繳交，無法批改'), findsOneWidget);
    expect(_editable(tester, _feedback).focusNode.hasFocus, isTrue);
  });

  testWidgets('holding Enter does not run through the class', (tester) async {
    await _open(tester, grades: []);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    // Not handled: the platform turns it into the field's action. The repeats are swallowed.
    expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter), isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
  });

  testWidgets('a wide window gives the submissions its whole width, from the margin the heading has', (tester) async {
    final api = await staffApi({
      'GET /assignments/h1/submissions': (o) async => json({
        'results': [subJson('u1', 1, fileId: 'f9')],
        'next_cursor': null,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/assignments/h1', size: const Size(1920, 1080));
    final row = tester.getRect(find.byKey(const ValueKey('sub-u1')));
    expect((row.left, row.right), (16, 1920 - 16));
    // The heading above starts on the same edge.
    expect(tester.getTopLeft(find.byKey(const ValueKey('hw-count'))).dx, tester.getTopLeft(find.byKey(const ValueKey('sub-u1'))).dx);
    tester.view.physicalSize = const Size(390, 844) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const ValueKey('sub-u1'))).width, 390 - 32);
  });

  for (final size in [const Size(390, 844), const Size(1280, 900)]) {
    testWidgets('the dialog meets the accessibility guidelines (${size.width.toInt()})', (tester) async {
      final handle = tester.ensureSemantics();
      await _open(tester, grades: [], size: size);
      await expectAccessible(tester);
      expect(find.bySemanticsLabel(RegExp('a.pdf')), findsWidgets);
      handle.dispose();
    });
  }
}
