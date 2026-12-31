import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/forms/form_card.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';

Future<FakeApi> staffApi(Routes extra, {String status = 'closed'}) => signedInApi({
  ...activityRoutes(),
  'GET /activities/q1': (o) async => json(examJson(status: status)),
  'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
  ...extra,
});

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<void> typeIn(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.pump();
}

/// Reads of the answers that are answered by hand, in the order they were asked ([what]: the student or item).
class _Held {
  final asked = <(String what, Completer<FakeResponse> reply)>[];

  Future<FakeResponse> call(String what) {
    final reply = Completer<FakeResponse>();
    asked.add((what, reply));
    return reply.future;
  }

  List<String> get whats => [for (final a in asked) a.$1];
}

FakeResponse _rows(List<Map<String, Object?>> rows) =>
    json({'source': 'd1', 'phase': 'closed', 'anonymous': false, 'results': rows, 'next_cursor': null});

FakeResponse _rowsOfStudent(String user) => _rows([gradeRow('r-$user', user: user)]);

FakeResponse _rowsOfItem(String item) => _rows([gradeRow('r-$item', item: item)]);

/// Answers the [n]th read and lets the page take it in (no settling: a spinner may be turning).
Future<void> _reply(WidgetTester tester, _Held held, int n, FakeResponse response) async {
  held.asked[n].$2.complete(response);
  await pumpFrames(tester);
}

Future<void> _press(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await pumpFrames(tester);
}

/// The student grading page on s1, whose answers have arrived.
Future<(FakeApi, _Held)> _byStudent(WidgetTester tester) async {
  final held = _Held();
  final api = await staffApi({
    'GET /activities/q1/responses': (o) => held('${o.queryParameters['user']}'),
    for (final u in ['s1', 's2']) 'PATCH /responses/r-$u/grade': (o) async => FakeResponse.error(503, 'common.errUnavailable'),
  });
  await bootApp(tester, api, location: '/courses/c1/activities/q1/grading?user=s1', settle: false, size: const Size(900, 1600));
  await pumpFrames(tester);
  await _reply(tester, held, 0, _rowsOfStudent('s1'));
  return (api, held);
}

/// The per-item grading page on the first of two written questions, whose answers have arrived.
Future<(FakeApi, _Held)> _byItems(WidgetTester tester) async {
  final held = _Held();
  final api = await staffApi({
    'GET /activities/q1': (o) async => json(
      examJson(
        status: 'closed',
        items: [
          examItem('i2', type: 'text', prompt: '說明理由'),
          examItem('i3', type: 'text', prompt: '再說明'),
        ],
      ),
    ),
    'GET /activities/q1/responses': (o) => held('${o.queryParameters['item']}'),
    'POST /activities/q1/grades:bulk': (o) async => FakeResponse.error(503, 'common.errUnavailable'),
  });
  await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', settle: false, size: const Size(900, 1600));
  await pumpFrames(tester);
  await _reply(tester, held, 0, _rowsOfItem('i2'));
  return (api, held);
}

Future<void> _pickItem(WidgetTester tester, String label) async {
  await _press(tester, 'grading-item');
  await tester.tap(find.text(label).last);
  await pumpFrames(tester);
}

/// Types a score for the row on screen and saves: what the save sends names the answer it goes to.
Future<void> _scoreAndSave(WidgetTester tester, String responseId) async {
  await tester.enterText(find.byKey(ValueKey('grade-$responseId')), '2');
  await tester.pump();
  await _press(tester, 'grading-save');
}

void main() {
  testWidgets('whole class per item: progress, validation, bulk save; a moved grade_rev is reloaded (T-EXAM-05)', (tester) async {
    final bulks = <Map<String, dynamic>>[];
    var reloaded = false;
    final api = await staffApi({
      'GET /activities/q1/responses': (o) async {
        expect(o.queryParameters['item'], 'i2');
        return json({
          'source': 'd1',
          'phase': 'closed',
          'anonymous': false,
          'results': [
            gradeRow('r1', score: 2.5, rev: 1, graded: true),
            gradeRow('r2', user: 's2', name: '學生乙', text: '不知道', rev: reloaded ? 1 : 0, score: reloaded ? 1 : null, graded: reloaded),
            gradeRow('r3', user: 's4', name: '學生丁', text: '答案', rev: 0),
          ],
          'next_cursor': null,
        });
      },
      'POST /activities/q1/grades:bulk': (o) async {
        bulks.add(bodyOf(o));
        reloaded = true;
        return json({
          'item_id': 'i2',
          'points': 5,
          'updated': 1,
          'results': [
            {
              'response_id': 'r3',
              'item_id': 'i2',
              'user_id': 's4',
              'submission_id': 'sub4',
              'score': 4,
              'graded_by': 'u1',
              'graded_at': 1,
              'grade_rev': 1,
            },
          ],
          'conflicts': [
            {'response_id': 'r2', 'current_rev': 1},
          ],
        });
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(900, 1600));
    // Only the open-answer item needs grading.
    expect(find.text('第 2 題 · 說明理由'), findsOneWidget);
    expect(find.text('已批改 1 / 3'), findsOneWidget);
    expect(find.text('因為如此'), findsOneWidget);

    await typeIn(tester, 'grade-r2', '6');
    expect(find.text('分數不可超過配分'), findsOneWidget);
    // Save goes to that score instead of sending anything.
    await tapKey(tester, 'grading-save');
    expect(bulks, isEmpty);
    expect(
      tester
          .widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('grade-r2')), matching: find.byType(EditableText)))
          .focusNode
          .hasFocus,
      isTrue,
    );
    await typeIn(tester, 'grade-r2', '3.5');
    await tapKey(tester, 'grade-full-r3');
    await tester.pump();
    await tapKey(tester, 'grading-save');
    expect(bulks.single, {
      'item_id': 'i2',
      'grades': [
        {'response_id': 'r2', 'score': 3.5, 'rev': 0},
        {'response_id': 'r3', 'score': 5.0, 'rev': 0},
      ],
    });
    expect(find.text('1 筆分數已被其他人修改，已重新載入，請確認後再儲存'), findsOneWidget);
    // The other grader's score is shown now.
    expect(tester.widget<UTextField>(find.byKey(const ValueKey('grade-r2'))).controller!.text, '1');
  });

  testWidgets('one student at a time: choice items auto-scored, PATCH with grade_rev, conflict reloads', (tester) async {
    final patches = <String, Map<String, dynamic>>{};
    final api = await staffApi({
      'GET /activities/q1/responses': (o) async {
        expect(o.queryParameters['user'], 's2');
        return json({
          'source': 'd1',
          'phase': 'closed',
          'anonymous': false,
          'results': [
            gradeRow('r2', user: 's2', name: '學生乙', text: '不知道', rev: 3),
            gradeRow('r9', item: 'i1', user: 's2', name: '學生乙', options: ['i1a'], score: 5),
          ],
          'next_cursor': null,
        });
      },
      'PATCH /responses/r2/grade': (o) async {
        patches['r2'] = bodyOf(o);
        return json({
          'response_id': 'r2',
          'item_id': 'i2',
          'user_id': 's2',
          'submission_id': 'sub2',
          'score': 1.25,
          'graded_by': 'u1',
          'graded_at': 1,
          'grade_rev': 4,
          'points': 5,
          'submission': {'submission_id': 'sub2', 'status': 'graded', 'auto_score': 5, 'manual_score': 1.25, 'total_score': 6.25},
        });
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading?user=s2', size: const Size(900, 1600));
    expect(find.text('自動計分 5 / 5 分'), findsOneWidget);
    expect(find.byKey(const ValueKey('grade-r9')), findsNothing);
    await typeIn(tester, 'grade-r2', '1.25');
    await tapKey(tester, 'grading-save');
    expect(patches['r2'], {'score': 1.25, 'rev': 3});
    expect(find.text('已儲存 1 筆分數'), findsOneWidget);
    expect(find.textContaining('總分 6.25 / 10 分'), findsOneWidget);
  });

  testWidgets('one student: time and changes under the answer, where they are recorded; not in the view by question', (tester) async {
    final api = await staffApi({
      'GET /activities/q1/responses': (o) async => _rows([
        if (o.queryParameters['item'] == null) gradeRow('r0', item: 'i1', text: null, options: ['i1a'], score: 5),
        gradeRow('r1', activeMs: 192400, changes: 3),
      ]),
      'PATCH /responses/r1/grade': (o) async => json({
        'response_id': 'r1',
        'item_id': 'i2',
        'score': 4,
        'graded_by': 'u1',
        'graded_at': 1,
        'grade_rev': 1,
        'submission_id': 'sub1',
        'submission_status': 'graded',
        'total_score': 9,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading?user=s1', size: const Size(900, 1600));
    final line = find.text('約 3 分 12 秒，修改 3 次');
    expect(line, findsOneWidget);
    expect(find.textContaining('修改'), findsOneWidget, reason: 'nothing of the one without a record');
    expect(tester.getTopLeft(line).dy, greaterThan(tester.getBottomLeft(find.byKey(const ValueKey('grade-text-r1'))).dy));
    // A grade changes nothing of it.
    await typeIn(tester, 'grade-r1', '4');
    await tapKey(tester, 'grading-save');
    expect(api.calls('PATCH', '/responses/r1/grade'), hasLength(1));
    expect(line, findsOneWidget);
    await tester.tap(find.text('依題目批改'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('grade-row-r1')), findsOneWidget);
    expect(find.textContaining('修改'), findsNothing);
  });

  testWidgets('one student: a 409 conflict is reported and the student reloaded', (tester) async {
    var loads = 0;
    final api = await staffApi({
      'GET /activities/q1/responses': (o) async {
        loads++;
        return json({
          'source': 'd1',
          'phase': 'closed',
          'anonymous': false,
          'results': [gradeRow('r2', user: 's2', name: '學生乙', rev: loads == 1 ? 0 : 2, score: loads == 1 ? null : 4, graded: loads > 1)],
          'next_cursor': null,
        });
      },
      'PATCH /responses/r2/grade': (o) async => FakeResponse.error(409, 'common.errConflict', extra: {'current_rev': 2}),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading?user=s2', size: const Size(900, 1600));
    await typeIn(tester, 'grade-r2', '3');
    await tapKey(tester, 'grading-save');
    expect(loads, 2);
    expect(find.text('1 筆分數已被其他人修改，已重新載入，請確認後再儲存'), findsOneWidget);
    expect(tester.widget<UTextField>(find.byKey(const ValueKey('grade-r2'))).controller!.text, '4');
  });

  testWidgets('switching students with unsaved grades asks first; next / previous follow the seat order', (tester) async {
    final api = await staffApi({
      'GET /activities/q1/responses': (o) async => json({
        'source': 'd1',
        'phase': 'closed',
        'anonymous': false,
        'results': [gradeRow('r-${o.queryParameters['user']}', user: '${o.queryParameters['user']}')],
        'next_cursor': null,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(900, 1600));
    await tester.tap(find.text('依學生批改'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('grade-r-s1')), findsOneWidget);
    // s3 never handed in: not in the picker, so s2 is the last.
    await typeIn(tester, 'grade-r-s1', '2');
    await tapKey(tester, 'grading-next');
    expect(find.text('有未儲存的分數'), findsOneWidget);
    await tapKey(tester, 'confirm-ok');
    expect(find.byKey(const ValueKey('grade-r-s2')), findsOneWidget);
    expect(tester.widget<UIconButton>(find.byKey(const ValueKey('grading-next'))).onPressed, isNull);
  });

  testWidgets('grading waits until the exam has settled', (tester) async {
    final api = await staffApi(const {}, status: 'flushing');
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(900, 1600));
    expect(find.text('考卷結束並結算完成後才能批改'), findsOneWidget);
    expect(api.calls('GET', '/activities/q1/responses'), isEmpty);
  });

  testWidgets('an exam of choice items only has nothing to grade', (tester) async {
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(examJson(status: 'closed', items: [examItem('i1')])),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(900, 1600));
    expect(find.byKey(const ValueKey('grading-empty')), findsOneWidget);
  });

  group('an answer that comes after the grader has moved on changes nothing', () {
    for (final fails in [false, true]) {
      final how = fails ? 'fails' : 'arrives';

      testWidgets('next then previous, and the first read $how late', (tester) async {
        final (api, held) = await _byStudent(tester);
        await _press(tester, 'grading-next');
        await _press(tester, 'grading-prev');
        expect(held.whats, ['s1', 's2', 's1']);
        await _reply(tester, held, 2, _rowsOfStudent('s1'));
        await _reply(tester, held, 1, fails ? FakeResponse.error(503, 'common.errUnavailable') : _rowsOfStudent('s2'));
        expect(find.byKey(const ValueKey('grade-r-s1')), findsOneWidget);
        expect(find.byKey(const ValueKey('grade-r-s2')), findsNothing);
        expect(find.byType(ErrorView), findsNothing);
        await _scoreAndSave(tester, 'r-s1');
        expect(api.calls('PATCH', '/responses/r-s1/grade'), hasLength(1));
        expect(api.calls('PATCH', '/responses/r-s2/grade'), isEmpty);
      });

      testWidgets('the same between two questions: the first read $how late', (tester) async {
        final (api, held) = await _byItems(tester);
        await _pickItem(tester, '第 2 題 · 再說明');
        await _pickItem(tester, '第 1 題 · 說明理由');
        expect(held.whats, ['i2', 'i3', 'i2']);
        await _reply(tester, held, 2, _rowsOfItem('i2'));
        await _reply(tester, held, 1, fails ? FakeResponse.error(503, 'common.errUnavailable') : _rowsOfItem('i3'));
        expect(find.byKey(const ValueKey('grade-r-i2')), findsOneWidget);
        expect(find.byKey(const ValueKey('grade-r-i3')), findsNothing);
        expect(find.byType(ErrorView), findsNothing);
        await _scoreAndSave(tester, 'r-i2');
        final sent = bodyOf(api.calls('POST', '/activities/q1/grades:bulk').single);
        expect(sent['item_id'], 'i2');
        expect([for (final g in sent['grades'] as List) (g as Map)['response_id']], ['r-i2']);
      });
    }

    testWidgets('the previous student\'s answer does not end the wait for the next one', (tester) async {
      final (_, held) = await _byStudent(tester);
      await _press(tester, 'grading-next');
      await _press(tester, 'grading-prev');
      await _reply(tester, held, 1, _rowsOfStudent('s2'));
      // Still loading: not "no answers yet".
      expect(find.byKey(const ValueKey('grading-no-answers')), findsNothing);
      expect(find.byKey(const ValueKey('grade-r-s2')), findsNothing);
      await _reply(tester, held, 2, _rowsOfStudent('s1'));
      expect(find.byKey(const ValueKey('grade-r-s1')), findsOneWidget);
    });

    testWidgets('a second read of the same student does not wipe what was typed after the first', (tester) async {
      final (_, held) = await _byStudent(tester);
      await _press(tester, 'grading-next');
      await _press(tester, 'grading-prev');
      // The next arrow is still busy with its first press, so the third move is made in the picker.
      await _press(tester, 'grading-student-s1');
      await tester.tap(find.textContaining('學生乙').last);
      await pumpFrames(tester);
      expect(held.whats, ['s1', 's2', 's1', 's2']);
      await _reply(tester, held, 3, _rowsOfStudent('s2'));
      await tester.enterText(find.byKey(const ValueKey('grade-r-s2')), '3');
      await tester.pump();
      await _reply(tester, held, 1, _rowsOfStudent('s2'));
      expect(tester.widget<UTextField>(find.byKey(const ValueKey('grade-r-s2'))).controller!.text, '3');
    });

    testWidgets('until the next student\'s answers are there, nothing of the previous one can be saved', (tester) async {
      final (api, held) = await _byStudent(tester);
      await tester.enterText(find.byKey(const ValueKey('grade-r-s1')), '2');
      await tester.pump();
      await _press(tester, 'grading-next');
      await _press(tester, 'confirm-ok');
      Future<void> saveByKeys() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await pumpFrames(tester);
      }

      Object? button() => tester.widget<SubmitButton>(find.byKey(const ValueKey('grading-save'))).onPressed;
      expect(button(), isNull);
      await saveByKeys();
      // Nor when the read fails: the rows of before do not come back.
      await _reply(tester, held, 1, FakeResponse.error(503, 'common.errUnavailable'));
      expect(button(), isNull);
      await saveByKeys();
      expect(api.calls('PATCH', '/responses/r-s1/grade'), isEmpty);
    });
  });

  testWidgets('non-AI grading rows and auto source chip use check/clipboard icons, not sparkles', (tester) async {
    final api = await staffApi({
      'GET /activities/q1/responses': (o) async => json({
        'source': 'd1',
        'phase': 'closed',
        'anonymous': false,
        'results': [
          gradeRow('r-choice', item: 'i1', user: 's2', name: '學生乙', options: ['i1a'], score: 5, graded: true),
          gradeRow('r-manual', item: 'i2', user: 's2', name: '學生乙', score: 0, graded: true)..['graded_at'] = null,
        ],
        'next_cursor': null,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading?user=s2', size: const Size(900, 1600));
    expect(find.byIcon(AppIcons.sparkles), findsNothing);
    expect(
      find.descendant(of: find.byKey(const ValueKey('grade-row-r-choice')), matching: find.byIcon(AppIcons.checkCheck)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(const ValueKey('grade-source-r-manual')), matching: find.byIcon(AppIcons.clipboardCheck)),
      findsOneWidget,
    );
  });
}
