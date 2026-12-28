import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_fixtures.dart';

Future<FakeApi> staffApi(Routes extra) => signedInApi({
  ...activityRoutes(),
  'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
  'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
  'GET /activities/q1/responses': (o) async =>
      json({'source': 'd1', 'phase': 'closed', 'anonymous': false, 'results': <Object>[], 'next_cursor': null}),
  ...extra,
});

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('exam statistics: summary, distribution, items and students (T-EXAM-06)', (tester) async {
    final api = await staffApi(const {});
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(1280, 2000));
    expect(find.text('考試統計 · 期中考'), findsOneWidget);
    expect(find.text('已交卷 2 / 3 人'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-stat-average'))).data, '6.25');
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-stat-max'))).data, '7.5');
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-bucket-5'))).data, '1 人');
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-stat-item-0-status'))).data, '答對 2 人（100%）');
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-stat-item-1-status'))).data, '已批改 1 / 2');
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-stat-item-1-avg'))).data, '平均 2.5（50%）');
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-student-s1-total'))).data, '7.5');
    expect(find.text('未作答'), findsOneWidget); // s3 never opened it

    // A student row opens their paper in grading.
    await tester.tap(find.text('學生乙 A002'));
    await tester.pumpAndSettle();
    expect(find.text('批改 · 期中考'), findsOneWidget);
    expect(api.calls('GET', '/activities/q1/responses').single.queryParameters['user'], 's2');
  });

  testWidgets('statistics before the exam has settled: the error and a retry', (tester) async {
    var calls = 0;
    final api = await staffApi({
      'GET /activities/q1/exam-stats': (o) async => ++calls == 1 ? FakeResponse.error(409, 'live.errSettling') : json(examStatsJson()),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(900, 1600));
    expect(find.text('題目正在結算，請稍候再試'), findsOneWidget);
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.text('已交卷 2 / 3 人'), findsOneWidget);
  });

  testWidgets('score export: POST exports kind exam_scores with the activity (Idempotency-Key)', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'POST /courses/c1/exports': (o) async {
        sent = bodyOf(o);
        expect(o.headers['Idempotency-Key'], isA<String>());
        return json({'id': 'e1', 'kind': 'exam_scores', 'format': 'xlsx', 'status': 'queued', 'created_at': 1}, 202);
      },
      'GET /courses/c1/exports': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(900, 1600));
    await tapKey(tester, 'exam-stats-export');
    expect(find.text('匯出成績'), findsWidgets);
    await tester.tap(find.text('XLSX'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('export-start')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('export-start')));
    await pumpFrames(tester, 4);
    expect(sent, {
      'kind': 'exam_scores',
      'format': 'xlsx',
      'params': {'activity_id': 'q1'},
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('bank: a settled exam offers grading, statistics and the score export', (tester) async {
    final api = await staffApi(const {});
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 1600));
    expect(find.byKey(const ValueKey('exam-grading')), findsOneWidget);
    await tapKey(tester, 'act-export-menu');
    expect(find.byKey(const ValueKey('act-export')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-export')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tapKey(tester, 'act-more');
    await tapKey(tester, 'exam-stats');
    expect(find.text('考試統計 · 期中考'), findsOneWidget);
  });

  testWidgets('console: exam.submitted updates the hand-in count; reveal is offered for exams', (tester) async {
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(examJson(status: 'open', endsAt: DateTime.now().millisecondsSinceEpoch + 600000)),
      'GET /activities/q1/stats': (o) async => json({'source': 'live', 'phase': 'open', 'stats': statsJson(roster: 30)}),
    });
    await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false, size: const Size(900, 1600));
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(
          kind: 'exam',
          items: [
            examItem('i1'),
            examItem('i2', type: 'text'),
          ],
        ),
      ],
    );
    expect(find.byKey(const ValueKey('exam-submitted-count')), findsNothing);
    api.live.last.push('exam.submitted', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, 'submitted_count': 4});
    await tester.pumpAndSettle();
    expect(find.text('已交卷 4 / 30 人'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-reveal')), findsOneWidget);
    // Both items of the exam show (not only the first).
    expect(find.byKey(const ValueKey('question-1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('live state: exam.submitted of another run is ignored', () {
    var s = reduceLive(
      const LiveState(),
      LiveEnvelope(
        type: 'snapshot',
        seq: 1,
        ts: 0,
        data: {
          'activities': [liveActivity(kind: 'exam', runNo: 2)],
        },
      ),
    );
    s = reduceLive(s, LiveEnvelope(type: 'exam.submitted', seq: 2, ts: 0, data: {'activity_id': 'q1', 'run_no': 1, 'submitted_count': 9}));
    expect(s.activities['q1']!.submittedCount, isNull);
    s = reduceLive(s, LiveEnvelope(type: 'exam.submitted', seq: 3, ts: 0, data: {'activity_id': 'q1', 'run_no': 2, 'submitted_count': 3}));
    expect(s.activities['q1']!.submittedCount, 3);
    expect(s.activities['q1']!.isExam, isTrue);
  });
}
