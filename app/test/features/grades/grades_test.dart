import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../stats/my_stats_test.dart' show myStatsJson, studentApi;
import '../stats/stats_test.dart' show statsRoutes;

Map<String, Object?> schemeJson({int rev = 1, bool visible = false}) => {
  'weights': {'attendance': 40, 'answer_rate': 30, 'correct_rate': 0, 'exam': 30, 'homework': 0, 'peer': 0},
  'attendance': {'late_credit': 50, 'leave_credit': null},
  'visible_to_students': visible,
  'rev': rev,
  'updated_at': 1,
};

Map<String, Object?> gradesJson() => {
  'components': [
    {'key': 'attendance', 'weight': 40, 'available': true},
    {'key': 'answer_rate', 'weight': 30, 'available': true},
    {'key': 'exam', 'weight': 30, 'available': false},
  ],
  'results': [
    {
      'user_id': 'u1',
      'display_name': '學生u1',
      'student_no': 'B1',
      'seat_no': 1,
      'scores': {'attendance': 1, 'answer_rate': 0.5, 'exam': null},
      'total': 78.57,
    },
    {
      'user_id': 'u2',
      'display_name': '學生u2',
      'student_no': 'B2',
      'seat_no': 2,
      'scores': {'attendance': 0.25, 'answer_rate': null, 'exam': null},
      'total': 14.29,
    },
  ],
  'next_cursor': null,
};

const _large = Size(1280, 900);

void main() {
  testWidgets('staff: weighted grade table, components without data struck out', (tester) async {
    final api = await signedInApi({...statsRoutes(), 'GET /courses/c1/grades': (o) async => json(gradesJson())});
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    await tester.tap(find.byKey(const ValueKey('stats-tab-grades')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('grades-table')), findsOneWidget);
    expect(find.text('78.6'), findsOneWidget);
    expect(find.text('14.3'), findsOneWidget);
    final exam = tester.widget<Text>(find.byKey(const ValueKey('grade-component-exam')));
    expect(exam.style?.decoration, TextDecoration.lineThrough);
    expect(find.text('考卷'), findsNothing); // no column for a component without data
    expect(api.calls('GET', '/courses/c1/grades').single.queryParameters['limit'], 100);
  });

  testWidgets('staff: one column per assignment — score, not graded, handed in or not (T-HW-03)', (tester) async {
    final body = gradesJson()
      ..['assignments'] = [
        {'id': 'h1', 'title': '報告', 'due_at': null, 'max_score': 10, 'scores_released': true},
        {'id': 'h2', 'title': '心得', 'due_at': null, 'max_score': null, 'scores_released': false},
        {'id': 'h3', 'title': '期中報告', 'due_at': null, 'max_score': 20, 'scores_released': false},
      ];
    final rows = body['results']! as List<Map<String, Object?>>;
    rows[0]['homework'] = {
      'h1': {'submitted': true, 'score': 7.5},
      'h2': {'submitted': true, 'score': null},
    };
    rows[1]['homework'] = {
      'h1': {'submitted': true, 'score': null},
      'h2': {'submitted': false, 'score': null},
    };
    final api = await signedInApi({...statsRoutes(), 'GET /courses/c1/grades': (o) async => json(body)});
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    await tester.tap(find.byKey(const ValueKey('stats-tab-grades')));
    await tester.pumpAndSettle();
    expect(find.text('報告（滿分 10 分）'), findsOneWidget);
    // Not released yet: marked like the export column.
    expect(find.text('期中報告（滿分 20 分，未公布）'), findsOneWidget);
    expect(find.textContaining('心得'), findsOneWidget);
    expect(find.text('7.5'), findsOneWidget);
    expect(find.text('未評分'), findsOneWidget);
    expect(find.text('已繳交'), findsOneWidget);
    expect(find.text('未繳交'), findsNWidgets(3)); // h2 of row 2, and h3 (nothing handed in) of both rows
  });

  testWidgets('staff: edit weights; save stays off until they add up to 100', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...statsRoutes(),
      'GET /courses/c1/grades': (o) async => json(gradesJson()),
      'GET /courses/c1/grade-scheme': (o) async => json(schemeJson()),
      'PUT /courses/c1/grade-scheme': (o) async {
        sent = bodyOf(o);
        return json({...schemeJson(rev: 2), ...sent!});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    await tester.tap(find.byKey(const ValueKey('stats-tab-grades')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('grade-settings')));
    await tester.pumpAndSettle();
    expect(find.text('合計 100%'), findsOneWidget);

    await tester.enterText(
      find.descendant(of: find.byKey(const ValueKey('grade-weight-homework')), matching: find.byType(EditableText)),
      '20',
    );
    await tester.pump();
    expect(find.text('合計 120%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('grade-save')));
    await tester.pump();
    expect(sent, isNull);

    await tester.enterText(
      find.descendant(of: find.byKey(const ValueKey('grade-weight-attendance')), matching: find.byType(EditableText)),
      '20',
    );
    await tester.tap(find.byKey(const ValueKey('grade-visible')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('grade-save')));
    await tester.pumpAndSettle();
    expect(sent?['rev'], 1);
    expect(sent?['weights'], containsPair('homework', 20));
    expect(sent?['weights'], containsPair('attendance', 20));
    expect(sent?['attendance'], {'late_credit': 50, 'leave_credit': null});
    expect(sent?['visible_to_students'], true);
    expect(find.byKey(const ValueKey('grade-save')), findsNothing);
    expect(api.calls('GET', '/courses/c1/grades'), hasLength(2)); // reloaded after saving
  });

  testWidgets('student: grade card only when the course shows it', (tester) async {
    final api = await studentApi({
      'GET /courses/c1/me/stats': (o) async => json(myStatsJson()),
      'GET /courses/c1/me/grade': (o) async => json({
        'components': [
          {'key': 'attendance', 'weight': 60, 'available': true},
          {'key': 'exam', 'weight': 40, 'available': false},
        ],
        'scores': {'attendance': 0.875, 'exam': null},
        'total': 87.5,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('my-grade')), findsOneWidget);
    expect(find.text('87.5'), findsOneWidget);
    expect(find.textContaining('出席 60%'), findsOneWidget);
    expect(find.textContaining('考卷'), findsNothing);
  });

  testWidgets('student who is auditing: told there is no course grade', (tester) async {
    final api = await studentApi({
      'GET /courses/c1/me/stats': (o) async => json(myStatsJson()),
      'GET /courses/c1/me/grade': (o) async =>
          json({'components': <Object>[], 'scores': <String, Object?>{}, 'total': null, 'auditing': true}),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('my-grade-auditing')), findsOneWidget);
  });

  testWidgets('student: hidden grade leaves no trace', (tester) async {
    final api = await studentApi({
      'GET /courses/c1/me/stats': (o) async => json(myStatsJson()),
      'GET /courses/c1/me/grade': (o) async => FakeResponse.error(403, 'grades.errHidden'),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('my-stats')), findsOneWidget);
    expect(find.byKey(const ValueKey('my-grade')), findsNothing);
  });
}
