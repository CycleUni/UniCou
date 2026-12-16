import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../a11y/accessibility_test.dart' show expectAccessible;
import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';

Map<String, Object?> patternsJson({String status = 'ok', List<Object>? students}) => {
  'activity_id': 'q1',
  'run_no': 2,
  'status': status,
  'paper_count': 30,
  'min_papers': 10,
  'students':
      students ??
      [
        {
          'user_id': 'u1',
          'display_name': '王小明',
          'seat_no': 3,
          'student_no': 'B1',
          'reasons': [
            {'code': 'fast', 'seconds_per_item': 2.0, 'class_median_seconds_per_item': 38.5, 'correct': 4, 'scored': 20},
            {'code': 'same_position', 'run_length': 12, 'position': 3, 'correct_in_run': 2},
            {'code': 'reversed_difficulty', 'easy_correct': 1, 'easy_count': 10, 'hard_correct': 8, 'hard_count': 10},
            // A rule from a newer server is skipped.
            {'code': 'something_new'},
          ],
        },
      ],
};

void main() {
  Future<void> open(WidgetTester tester, Map<String, Object?> body) async {
    final api = await signedInApi({...activityRoutes(), 'GET /activities/q1/answer-patterns': (o) async => json(body)});
    await bootApp(tester, api, location: '/courses/c1/activities/q1/answer-patterns', size: const Size(500, 1400));
  }

  testWidgets('says it is for review only, and gives each reason with its numbers', (tester) async {
    await open(tester, patternsJson());
    expect(find.textContaining('僅供複查'), findsOneWidget);
    expect(find.textContaining('不代表作弊'), findsOneWidget);
    expect(find.text('30 份考卷中有 1 份值得看一下'), findsOneWidget);
    expect(find.text('座號 3 · 王小明'), findsOneWidget);
    expect(find.textContaining('平均每題 2 秒，全班中位數是 38.5 秒'), findsOneWidget);
    expect(find.textContaining('連續 12 題單選題都選畫面上的第 3 個選項'), findsOneWidget);
    expect(find.textContaining('答對率較低的 10 題中卻答對 8 題'), findsOneWidget);
    await expectAccessible(tester);
  });

  testWidgets('nothing to look at, and too few papers, are said plainly', (tester) async {
    await open(tester, patternsJson(students: []));
    expect(find.byKey(const ValueKey('patterns-none')), findsOneWidget);
  });

  testWidgets('too few papers', (tester) async {
    await open(tester, patternsJson(status: 'insufficient_data', students: []));
    expect(find.byKey(const ValueKey('patterns-too-few')), findsOneWidget);
  });

  testWidgets('entry from the exam statistics', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
      'GET /activities/q1/answer-patterns': (o) async => json(patternsJson()),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(900, 2000));
    await tester.tap(find.byKey(const ValueKey('exam-answer-patterns')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('patterns-notice')), findsOneWidget);
  });
}
