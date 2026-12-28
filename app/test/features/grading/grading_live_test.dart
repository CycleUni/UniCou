import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/changed_reader.dart';
import 'package:unicou_app/core/realtime/live_socket.dart' show LiveEnvelope;
import 'package:unicou_app/core/realtime/live_state.dart' show ContentEvent;
import 'package:unicou_app/features/exam/exam_models.dart';
import 'package:unicou_app/features/grading/grading_live.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';

GradeEntry entry(String id, {double? score, int rev = 0}) =>
    GradeEntry.fromJson(gradeRow(id, score: score, rev: rev, graded: score != null));

GradeUpdate upd(String id, double? score, int rev, {String? user, double? total}) =>
    GradeUpdate(responseId: id, gradeRev: rev, score: score, gradedBy: 'u2', gradedAt: 9, userId: user, totalScore: total);

Map<String, Object?> gradeEvent(List<Map<String, Object?>> rows, {String id = 'q1', String author = 'u2'}) => {
  'course_id': 'c1',
  'id': id,
  'op': 'grade',
  'updated_at': 5,
  'author_id': author,
  'rows': rows,
};

Map<String, Object?> eventRow(String rid, double? score, int rev, {String user = 's2', double? total}) => {
  'response_id': rid,
  'item_id': 'i2',
  'user_id': user,
  'score': score,
  'graded_by': 'u2',
  'graded_at': 9,
  'grade_rev': rev,
  'total_score': ?total,
};

Future<FakeApi> grading(WidgetTester tester, {required List<Map<String, dynamic>> Function() rows, void Function()? onRead}) async {
  final api = await signedInApi({
    ...activityRoutes(),
    ...liveTicketRoutes(),
    'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
    'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
    'GET /activities/q1/responses': (o) async {
      onRead?.call();
      return json({'source': 'd1', 'phase': 'closed', 'anonymous': false, 'results': rows(), 'next_cursor': null});
    },
  });
  await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(900, 1600));
  await connectLive(tester, api);
  return api;
}

String fieldText(WidgetTester tester, String rid) => tester.widget<UTextField>(find.byKey(ValueKey('grade-$rid'))).controller!.text;

void main() {
  group('mergeGrades', () {
    bool never(GradeEntry _) => false;

    test('a newer grade_rev replaces the grade in place; rows keep their place and answers', () {
      final rows = [entry('a'), entry('b', score: 1, rev: 1), entry('c')];
      final m = mergeGrades(rows, [upd('b', 4, 2)], isDirty: never);
      expect(m.rows.map((r) => r.responseId), ['a', 'b', 'c']);
      expect(m.rows[1].score, 4);
      expect(m.rows[1].gradeRev, 2);
      expect(m.rows[1].answer, rows[1].answer);
      expect(m.applied, {'b'});
      expect(m.held, isEmpty);
    });

    test('an equal or older grade_rev, an unknown response and an empty list change nothing (the same list comes back)', () {
      final rows = [entry('a', score: 1, rev: 3)];
      expect(identical(mergeGrades(rows, [upd('a', 9, 3), upd('a', 8, 2), upd('zz', 1, 9)], isDirty: never).rows, rows), isTrue);
      expect(mergeGrades(rows, const [], isDirty: never).changed, isFalse);
    });

    test('a row being edited is left alone (text and old grade_rev); their grade is held for a notice', () {
      final rows = [entry('a', score: 1, rev: 1), entry('b', rev: 0)];
      final m = mergeGrades(rows, [upd('a', 5, 2), upd('b', 3, 1)], isDirty: (r) => r.responseId == 'a');
      expect(m.rows[0].score, 1);
      expect(m.rows[0].gradeRev, 1); // saving still meets the 409
      expect(m.held.keys, ['a']);
      expect(m.held['a']!.score, 5);
      expect(m.rows[1].score, 3); // the other row applies
      expect(m.applied, {'b'});
    });

    test('the newest of several held grades wins', () {
      final m = mergeGrades([entry('a', rev: 1)], [upd('a', 2, 2), upd('a', 3, 4), upd('a', 9, 3)], isDirty: (_) => true);
      expect(m.held['a']!.gradeRev, 4);
    });

    test('a cleared grade (score null) applies like any other', () {
      final m = mergeGrades([entry('a', score: 2, rev: 1)], [upd('a', null, 2)], isDirty: never);
      expect(m.rows.single.score, isNull);
      expect(m.rows.single.graded, isFalse);
    });
  });

  group('GradeUpdate.fromEvent', () {
    ContentEvent parse(Map<String, Object?> data) => ContentEvent.parse(LiveEnvelope(type: 'grade.changed', seq: 0, ts: 0, data: data))!;

    test('reads the rows of this exam only', () {
      final e = parse(gradeEvent([eventRow('r1', 2.5, 3, total: 7.5)]));
      final u = GradeUpdate.fromEvent(e, activityId: 'q1').single;
      expect(u.responseId, 'r1');
      expect(u.score, 2.5);
      expect(u.gradeRev, 3);
      expect(u.totalScore, 7.5);
      expect(GradeUpdate.fromEvent(e, activityId: 'other'), isEmpty);
    });
  });

  group('ChangedReader', () {
    test('reads at once after a quiet time; hints inside the gap are ONE trailing read; nothing owed means no read', () {
      fakeAsync((async) {
        var reads = 0;
        final r = ChangedReader(() => reads++, gap: const Duration(seconds: 10));
        r.hint();
        expect(reads, 1);
        for (var i = 0; i < 20; i++) {
          async.elapse(const Duration(milliseconds: 100));
          r.hint();
        }
        expect(reads, 1);
        async.elapse(const Duration(seconds: 10));
        expect(reads, 2);
        // The trailing read opened a new gap; nothing was owed in it.
        async.elapse(const Duration(seconds: 30));
        expect(reads, 2);
        r.hint();
        expect(reads, 3);
        r.dispose();
        r.hint();
        async.elapse(const Duration(seconds: 30));
        expect(reads, 3);
      });
    });

    test('a screen that went away reads nothing', () {
      fakeAsync((async) {
        var reads = 0;
        var alive = true;
        final r = ChangedReader(() => reads++, gap: const Duration(seconds: 1), active: () => alive);
        alive = false;
        r.hint();
        expect(reads, 0);
      });
    });
  });

  testWidgets('another grader\'s grade is applied in place when its grade_rev is newer; an echo of the same rev is ignored', (
    tester,
  ) async {
    var reads = 0;
    final api = await grading(
      tester,
      onRead: () => reads++,
      rows: () => [gradeRow('r1', score: 2.5, rev: 1, graded: true), gradeRow('r2', user: 's2', name: '學生乙', text: '不知道', rev: 0)],
    );
    expect(fieldText(tester, 'r2'), '');
    final before = reads;
    api.live.last.push('grade.changed', data: gradeEvent([eventRow('r2', 4, 1)]));
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'r2'), '4');
    expect(find.text('已批改 2 / 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('grading-live-note')), findsOneWidget);
    // The same revision again, and an older one: nothing moves.
    api.live.last.push('grade.changed', data: gradeEvent([eventRow('r2', 9, 1), eventRow('r1', 9, 0)]));
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'r2'), '4');
    expect(fieldText(tester, 'r1'), '2.5');
    expect(reads, before); // events are applied, never read
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a row being typed in keeps its text and old rev; a notice shows their score; saving meets the conflict path', (
    tester,
  ) async {
    final patches = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...activityRoutes(),
      ...liveTicketRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
      'GET /activities/q1/responses': (o) async => json({
        'source': 'd1',
        'phase': 'closed',
        'anonymous': false,
        'results': [
          gradeRow(
            'r2',
            user: 's2',
            name: '學生乙',
            text: '不知道',
            rev: patches.isEmpty ? 0 : 1,
            score: patches.isEmpty ? null : 4,
            graded: patches.isNotEmpty,
          ),
        ],
        'next_cursor': null,
      }),
      'POST /activities/q1/grades:bulk': (o) async {
        patches.add(bodyOf(o));
        return json({
          'item_id': 'i2',
          'points': 5,
          'updated': 0,
          'results': <Object>[],
          'conflicts': [
            {'response_id': 'r2', 'current_rev': 1},
          ],
        });
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(900, 1600));
    await connectLive(tester, api);
    await tester.enterText(find.byKey(const ValueKey('grade-r2')), '2');
    await tester.pump();
    api.live.last.push('grade.changed', data: gradeEvent([eventRow('r2', 4, 1)]));
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'r2'), '2'); // not overwritten
    expect(find.byKey(const ValueKey('grade-theirs-r2')), findsOneWidget);
    expect(find.text('此題分數已由其他人改為 4，你的修改尚未儲存'), findsOneWidget);
    // Saving still carries the OLD rev, so the server refuses it and the existing reload path shows their score.
    await tester.tap(find.byKey(const ValueKey('grading-save')));
    await tester.pumpAndSettle();
    expect(patches.single['grades'], [
      {'response_id': 'r2', 'score': 2.0, 'rev': 0},
    ]);
    expect(fieldText(tester, 'r2'), '4');
    expect(find.byKey(const ValueKey('grade-theirs-r2')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('"use their score" takes it into the row', (tester) async {
    final api = await grading(
      tester,
      rows: () => [gradeRow('r2', user: 's2', name: '學生乙', text: '不知道', rev: 0)],
    );
    await tester.enterText(find.byKey(const ValueKey('grade-r2')), '2');
    await tester.pump();
    api.live.last.push('grade.changed', data: gradeEvent([eventRow('r2', 4, 1)]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('grade-theirs-use-r2')));
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'r2'), '4');
    expect(find.byKey(const ValueKey('grade-theirs-r2')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an exam_grading hint merges a fresh read without touching a row being typed; a hint for another exam does nothing', (
    tester,
  ) async {
    var reads = 0;
    var serverRev = 0;
    final api = await grading(
      tester,
      onRead: () => reads++,
      rows: () => [
        gradeRow('r1', score: serverRev == 0 ? null : 3, rev: serverRev, graded: serverRev > 0),
        gradeRow('r2', user: 's2', name: '學生乙', text: '不知道', score: serverRev == 0 ? null : 5, rev: serverRev, graded: serverRev > 0),
      ],
    );
    await tester.enterText(find.byKey(const ValueKey('grade-r2')), '1');
    await tester.pump();
    final before = reads;
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_grading', 'id': 'other-exam'});
    await tester.pumpAndSettle();
    expect(reads, before);
    serverRev = 1;
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_grading', 'id': 'q1'});
    await tester.pumpAndSettle();
    expect(reads, before + 1);
    expect(fieldText(tester, 'r1'), '3'); // applied
    expect(fieldText(tester, 'r2'), '1'); // mine, kept
    expect(find.byKey(const ValueKey('grade-theirs-r2')), findsOneWidget);
    // A burst of hints inside the gap is not another read right away.
    for (var i = 0; i < 5; i++) {
      api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_grading', 'id': 'q1'});
    }
    await tester.pumpAndSettle();
    expect(reads, before + 1);
    // The trailing read comes when the gap ends.
    await tester.pump(changedReadGap + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(reads, before + 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('exam statistics: a grade, a bulk hint or a correction reads them again, once per gap; another exam does not', (
    tester,
  ) async {
    final api = await signedInApi({
      ...activityRoutes(),
      ...liveTicketRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(1280, 2000));
    await connectLive(tester, api);
    final reads = api.calls('GET', '/activities/q1/exam-stats').length;
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_grading', 'id': 'q2'});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q1/exam-stats'), hasLength(reads));
    api.live.last.push('grade.changed', data: gradeEvent([eventRow('r1', 2, 1)]));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q1/exam-stats'), hasLength(reads + 1));
    api.live.last.push('grade.changed', data: gradeEvent([eventRow('r1', 3, 2)]));
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_grading', 'id': 'q1'});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q1/exam-stats'), hasLength(reads + 1));
    await tester.pump(changedReadGap + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q1/exam-stats'), hasLength(reads + 2));
    await tester.pumpWidget(const SizedBox());
  });
}
