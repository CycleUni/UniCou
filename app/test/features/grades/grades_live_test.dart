import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/changed_reader.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../stats/my_stats_test.dart' show myStatsJson, studentApi;
import '../stats/stats_test.dart' show statsRoutes;
import 'grades_test.dart' show gradesJson;

const _large = Size(1280, 900);

Map<String, Object?> hint(String scope, {String? id}) => {'course_id': 'c1', 'scope': scope, 'id': ?id};

void main() {
  testWidgets('staff grades table: signals that move a total re-read it once per gap, in place; others do nothing', (tester) async {
    var total = 78.57;
    final api = await signedInApi({
      ...statsRoutes(),
      ...liveTicketRoutes(),
      'GET /courses/c1/grades': (o) async {
        final body = gradesJson();
        (body['results']! as List<Map<String, Object?>>)[0]['total'] = total;
        return json(body);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('stats-tab-grades')));
    await tester.pumpAndSettle();
    expect(find.text('78.6'), findsOneWidget);
    final reads = api.calls('GET', '/courses/c1/grades').length;

    // Not about grades: nothing.
    api.live.last.push('course.changed', data: hint('roster'));
    api.live.last.push('course.changed', data: hint('from_the_future'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/grades'), hasLength(reads));

    // A co-grader's exam grade, an assignment score and a scheme change: the first reads, the rest wait for the gap.
    total = 80.0;
    api.live.last.push(
      'grade.changed',
      data: {
        'course_id': 'c1',
        'id': 'q1',
        'op': 'grade',
        'updated_at': 5,
        'rows': [
          {'response_id': 'r1', 'user_id': 'u1', 'score': 3, 'grade_rev': 1},
        ],
      },
    );
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/grades'), hasLength(reads + 1));
    expect(find.text('80.0'), findsOneWidget); // swapped in, the table never blanked
    expect(find.byKey(const ValueKey('grades-table')), findsOneWidget);
    total = 81.0;
    api.live.last.push('submission.changed', data: {'course_id': 'c1', 'id': 'h1', 'op': 'grade', 'updated_at': 5, 'rows': <Object>[]});
    api.live.last.push('course.changed', data: hint('grades'));
    api.live.last.push('course.changed', data: hint('exam_grading', id: 'q1'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/grades'), hasLength(reads + 1));
    await tester.pump(changedReadGap + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/grades'), hasLength(reads + 2)); // ONE trailing read for the three
    expect(find.text('81.0'), findsOneWidget);
    // A hand-in is not a grade.
    api.live.last.push('submission.changed', data: {'course_id': 'c1', 'id': 'h1', 'op': 'submit', 'updated_at': 5, 'rows': <Object>[]});
    await tester.pump(changedReadGap + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/grades'), hasLength(reads + 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('student grade card: a grades hint (or released assignment scores) reads it again, at most once per gap', (tester) async {
    var total = 87.5;
    final api = await studentApi({
      ...liveTicketRoutes(),
      'GET /courses/c1/me/stats': (o) async => json(myStatsJson()),
      'GET /courses/c1/me/grade': (o) async => json({
        'components': [
          {'key': 'attendance', 'weight': 60, 'available': true},
        ],
        'scores': {'attendance': 0.875},
        'total': total,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
    await connectLive(tester, api);
    expect(find.text('87.5'), findsOneWidget);
    final reads = api.calls('GET', '/courses/c1/me/grade').length;
    total = 91.0;
    api.live.last.push('course.changed', data: hint('grades', id: 'q1'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/me/grade'), hasLength(reads + 1));
    expect(find.text('91.0'), findsOneWidget);
    total = 92.0;
    api.live.last.push('course.changed', data: hint('assignments', id: 'h1'));
    api.live.last.push('course.changed', data: hint('grades'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/me/grade'), hasLength(reads + 1));
    await tester.pump(changedReadGap + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/me/grade'), hasLength(reads + 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('exam list: an exams hint reads the list once; another scope does not', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        list: [
          {...activityRow(id: 'e1', title: 'Midterm', status: 'closed'), 'kind': 'exam'},
        ],
      ),
      ...liveTicketRoutes(),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/exams', size: _large);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('exam-row-e1')), findsOneWidget);
    final reads = api.calls('GET', '/courses/c1/activities').length;
    api.live.last.push('course.changed', data: hint('groups'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/activities'), hasLength(reads));
    api.live.last.push('course.changed', data: hint('exams', id: 'e1'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/activities'), hasLength(reads + 1));
    await tester.pumpWidget(const SizedBox());
  });
}
