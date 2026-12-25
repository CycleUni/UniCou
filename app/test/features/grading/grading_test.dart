import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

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
    expect(find.text('分數不能超過配分'), findsOneWidget);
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
}
