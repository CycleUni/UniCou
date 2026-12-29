import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show liveExam, studentApi;

/// Exams have their own full-screen page (docs/05-seb-api.md §7). The live page lists the open ones as cards, so
/// several exams, or a question opened during one, never take each other's place; the exam page goes through the
/// exam-security gate.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Map<String, Object?> status({required bool required, bool satisfied = false}) => {
    'mode': required ? 'required' : 'off',
    'required': required,
    'exempt': false,
    'satisfied': satisfied,
    'methods': {'seb': required, 'take_a_test': false},
  };

  testWidgets('live page: an open exam is a card; its button opens the exam page, behind the gate', (tester) async {
    final api = await studentApi({'GET /activities/q1/seb/status': (o) async => json(status(required: true))});
    final c = await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(600, 1600));
    await connectLive(tester, api, activities: [liveExam()]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-exam-q1')), findsOneWidget);
    expect(find.byKey(const ValueKey('seb-required')), findsNothing); // not on the live page
    expect(find.byKey(const ValueKey('no-open-activity')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('live-exam-open-q1')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/c1/exam/q1'); // the address is the exam's: a reload stays on it
    expect(find.byKey(const ValueKey('exam-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('seb-required')), findsOneWidget);

    await tester.tap(find.descendant(of: find.byKey(const ValueKey('exam-page')), matching: find.byType(UBackButton)));
    await pumpFrames(tester); // the live tab's socket spinner never settles
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('live page: two exams and a question at once: the question has the page, the exams are one step back', (tester) async {
    final api = await studentApi({});
    await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(600, 1600));
    await connectLive(
      tester,
      api,
      activities: [
        liveExam(),
        {...liveExam(), 'activity_id': 'q2', 'title': 'Final'},
        liveActivity(id: 'q3'),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answer-q3')), findsOneWidget);
    expect(find.byKey(const ValueKey('submit-answer')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-exam-q1')), findsNothing);
    // One step back: the course's tabs, with both exams open on theirs.
    await tester.tap(find.byKey(const ValueKey('class-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answer-q3')), findsNothing);
    expect(find.text('2'), findsWidgets);
  });

  testWidgets('exam page: an exam without exam security shows the paper, full screen', (tester) async {
    final api = await studentApi({'GET /activities/q1/seb/status': (o) async => json(status(required: false))});
    await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1600));
    await connectLive(tester, api, activities: [liveExam()]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seb-required')), findsNothing);
    expect(find.byKey(const ValueKey('exam-submit')), findsOneWidget);
  });

  group('today on the live tab, every exam on exams', () {
    Map<String, dynamic> examRow(String id, String title, String status) => {
      ...activityJson(id: id, title: title, status: status),
      'kind': 'exam',
    };

    testWidgets('live tab: today\'s exams come with the course page, without a request of their own', (tester) async {
      final api = await studentApi({
        'GET /courses/c1': (o) async => json({
          ...courseDetail(role: 'student'),
          'badges': {'announcements': 0, 'assignments': 0, 'discussions': 0},
          'exams_today': [examRow('am', 'Morning test', 'closed')],
        }),
      });
      await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(600, 1600));
      await connectLive(tester, api);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-exam-am')), findsOneWidget);
      expect(api.calls('GET', '/courses/c1').first.queryParameters['exams_since'], isA<int>());
      expect(api.calls('GET', '/courses/c1/activities'), isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('live tab: an exam that ended today stays listed to look at; the exams tab lists every exam', (tester) async {
      final api = await studentApi({
        'GET /courses/c1/activities': (o) async {
          final q = o.queryParameters;
          if (q['kind'] != 'exam') return json({'results': <Object>[], 'next_cursor': null});
          return json({
            'results': [if (q['opened_since'] == null) examRow('old', 'Quiz week 1', 'closed'), examRow('am', 'Morning test', 'closed')],
            'next_cursor': null,
          });
        },
      });
      final c = await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(600, 1600));
      await connectLive(tester, api, activities: [liveExam()]);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('today-exams')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-exam-q1')), findsOneWidget); // open, from the live channel
      expect(find.byKey(const ValueKey('live-exam-am')), findsOneWidget); // ended today
      expect(find.byKey(const ValueKey('live-exam-old')), findsNothing); // not today: on exams only
      final sinceSent = api.calls('GET', '/courses/c1/activities').map((o) => o.queryParameters['opened_since']).whereType<Object>();
      expect(sinceSent, isNotEmpty);

      await tester.tap(find.text('考試').first);
      await tester.pumpAndSettle();
      expect(currentPath(c), '/courses/c1/exams');
      expect(find.byKey(const ValueKey('exams-tab')), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-row-old')), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-row-am')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exam-row-old')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/courses/c1/exam/old?from=exams');
    });

    testWidgets('live tab: attendance or a question opening and an exam settling re-read no list', (tester) async {
      final api = await studentApi({
        'GET /courses/c1/activities': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      });
      await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(600, 1600));
      await connectLive(tester, api, activities: [liveExam()]);
      await tester.pumpAndSettle();
      final reads = api.calls('GET', '/courses/c1/activities').length;
      final sheet = {'attendance_id': 'a1', 'title': '第 1 週', 'mode': 'qr', 'opened_at': 1000, 'closes_at': 9000};
      api.live.last
        ..push('attendance.opened', seq: 2, data: sheet)
        ..push('activity.opened', seq: 3, data: liveActivity(id: 'q2'))
        ..push('activity.closed', seq: 4, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'})
        ..push('activity.settled', seq: 5, data: {'activity_id': 'q1'});
      await tester.pumpAndSettle();
      // A class of 1000 sits on this tab: none of these may send it to the API.
      expect(api.calls('GET', '/courses/c1/activities'), hasLength(reads));
      // The open question has the room.
      expect(find.byKey(const ValueKey('live-exam-q1')), findsNothing);
      api.live.last
        ..push('activity.closed', seq: 6, data: {'activity_id': 'q2', 'closed_at': 0, 'reason': 'manual'})
        ..push('activity.settled', seq: 7, data: {'activity_id': 'q2'})
        ..push('attendance.closed', seq: 8, data: {'attendance_id': 'a1', 'closed_at': 0});
      await tester.pumpAndSettle();
      // The question that just ended keeps the page (its answer may still come); the ended exam is on the exams tab.
      expect(find.byKey(const ValueKey('activity-closed')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-exam-q1')), findsNothing);
      expect(api.calls('GET', '/courses/c1/activities'), hasLength(reads));
    });
  });
}
