import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';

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

Map<String, dynamic> keyedExam({String? key = 'Taipei\n台北', String status = 'closed'}) => examJson(
  status: status,
  items: [
    examItem('i1'),
    {...examItem('i2', type: 'text', prompt: '首都？', points: 5), 'correct_text': key},
  ],
);

void main() {
  test('text key lines: trimmed, blank lines dropped; keyed text items only (T-EXAM-07)', () {
    expect(textKeyLines('  a \n\n b\n'), ['a', 'b']);
    const keyed = ActivityItem(type: 'text', correctText: 'x');
    expect(keyed.isKeyedText, isTrue);
    expect(keyed.toInput()['correct_text'], 'x');
    expect(const ActivityItem(type: 'text', correctText: ' \n').isKeyedText, isFalse);
    expect(const ActivityItem(type: 'text', requireImage: true, correctText: 'x').toInput().containsKey('correct_text'), isFalse);
  });

  testWidgets('grading a keyed item: automatic vs manual labels, nothing unsaved, change the key and rescore', (tester) async {
    Map<String, dynamic>? put;
    var key = 'Taipei\n台北';
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json({...keyedExam(key: key), 'rev': 3}),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
      'GET /activities/q1/responses': (o) async => json({
        'source': 'd1',
        'phase': 'closed',
        'anonymous': false,
        'results': [
          gradeRow('r1', text: 'taipei', score: 5),
          gradeRow('r2', user: 's2', name: '學生乙', text: '台  北', score: 3, rev: 1, graded: true),
        ],
        'next_cursor': null,
      }),
      'PUT /activities/q1/items/i2/correct-text': (o) async {
        put = bodyOf(o);
        key = 'taipei';
        return json({'activity': keyedExam(key: key), 'regraded': 1, 'kept_manual': 1});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(900, 1600));
    expect(find.text('正確答案：Taipei / 台北'), findsOneWidget);
    expect(find.byKey(const ValueKey('grade-source-r1')), findsOneWidget);
    expect(find.text('自動'), findsOneWidget);
    expect(find.text('人工'), findsOneWidget);
    // Automatic scores are saved values: nothing to save.
    expect(find.text('已批改 2 / 2'), findsOneWidget);
    expect(
      tester.widget<UButton>(find.descendant(of: find.byKey(const ValueKey('grading-save')), matching: find.byType(UButton))).onPressed,
      isNull,
    );

    await tapKey(tester, 'grading-edit-key');
    expect(find.text('儲存後會重算本輪所有自動給分的答案；人工給過的分數不會被覆蓋。'), findsOneWidget);
    await typeIn(tester, 'grading-key-field', ' taipei \n\n');
    await tapKey(tester, 'grading-key-save');
    expect(put, {'correct_text': 'taipei', 'rev': 3});
    expect(find.text('已重算 1 筆，保留 1 筆人工分數'), findsOneWidget);
    expect(find.text('正確答案：taipei'), findsOneWidget);
  });

  testWidgets('a key change while the exam is open is refused with its message', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(keyedExam(key: null)),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
      'GET /activities/q1/responses': (o) async =>
          json({'source': 'd1', 'phase': 'closed', 'anonymous': false, 'results': <Object>[], 'next_cursor': null}),
      'PUT /activities/q1/items/i2/correct-text': (o) async => FakeResponse.error(409, 'exam.errKeyWhileOpen'),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(900, 1600));
    expect(find.text('未設正確答案：人工批改'), findsOneWidget);
    await tapKey(tester, 'grading-edit-key');
    await typeIn(tester, 'grading-key-field', 'a');
    await tapKey(tester, 'grading-key-save');
    expect(find.text('考試開放期間無法修改正確答案。請於考試結束後修改，系統將自動重新計算分數。'), findsOneWidget);
  });

  testWidgets('the editor sends an exam text item key; image answers have none', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...activityRoutes(),
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(keyedExam(status: 'ready'), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1800));
    await tester.tap(find.text('考卷'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('act-type')), matching: find.text('問答題')));
    await tester.pumpAndSettle();
    await typeIn(tester, 'act-prompt', '首都？');
    await typeIn(tester, 'exam-points', '5');
    // An image answer has no key.
    await tapKey(tester, 'act-require-image');
    expect(find.byKey(const ValueKey('exam-key')), findsNothing);
    await tapKey(tester, 'act-require-image');
    await typeIn(tester, 'exam-key', 'Taipei\n 台北 ');
    await typeIn(tester, 'act-title', '期中考');
    await tapKey(tester, 'act-save');
    final item = (sent!['items'] as List).single as Map;
    expect(item['correct_text'], 'Taipei\n台北');
  });
}
