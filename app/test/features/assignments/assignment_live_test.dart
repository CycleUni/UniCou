import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/assignments/assignment_live.dart';
import 'package:unicou_app/features/assignments/assignment_models.dart';

ContentEvent ev(String type, Map<String, dynamic> d) => ContentEvent.parse(LiveEnvelope(type: type, seq: 0, ts: 0, data: d))!;

Map<String, dynamic> hw(String id, {String title = '作業', int rev = 1, int? due = 100, String status = 'published'}) => {
  'id': id,
  'course_id': 'c1',
  'title': title,
  'body': '',
  'due_at': due,
  'status': status,
  'rev': rev,
  'attachments': <Object>[],
  'created_at': 1,
  'max_score': null,
  'scores_released': false,
};

ContentEvent aev(String op, String id, {Map<String, dynamic>? item, int rev = 1}) =>
    ev('assignment.changed', {'course_id': 'c1', 'id': id, 'op': op, 'rev': rev, 'updated_at': 5, 'item': ?item});

Assignment row(String id, {int rev = 1, MySubmission? mine}) =>
    Assignment(id: id, courseId: 'c1', title: '舊', rev: rev, mySubmission: mine);

void main() {
  group('foldAssignments', () {
    test('create is offered, never inserted; without content it is a read; a known one changes nothing', () {
      final items = [row('h1')];
      final f = foldAssignments(items, aev('create', 'h2', item: hw('h2')));
      expect(f.incoming?.id, 'h2');
      expect(identical(f.items, items), isTrue);
      expect(foldAssignments(items, aev('create', 'h3')).fetchId, 'h3');
      final dup = foldAssignments(items, aev('create', 'h1', item: hw('h1')));
      expect(dup.changed, isFalse);
    });

    test('an update newer than the row replaces it and keeps the viewer\'s own submission', () {
      const mine = MySubmission(fileId: 'f1', version: 2);
      final f = foldAssignments([row('h1', mine: mine)], aev('update', 'h1', item: hw('h1', title: '新', rev: 2), rev: 2));
      expect(f.items.single.title, '新');
      expect(f.items.single.rev, 2);
      expect(f.items.single.mySubmission, same(mine));
    });

    test('an old or repeated rev is ignored; no content is a read; due behaves like update', () {
      final items = [row('h1', rev: 3)];
      expect(identical(foldAssignments(items, aev('update', 'h1', item: hw('h1', rev: 3), rev: 3)).items, items), isTrue);
      expect(identical(foldAssignments(items, aev('update', 'h1', item: hw('h1', rev: 2), rev: 2)).items, items), isTrue);
      expect(foldAssignments(items, aev('update', 'h1', rev: 4)).fetchId, 'h1');
      final due = foldAssignments(items, aev('due', 'h1', item: hw('h1', rev: 4, due: 999), rev: 4));
      expect(due.items.single.dueAt, 999);
    });

    test('an update to a row that is not loaded is offered like a new one', () {
      final f = foldAssignments([row('h1')], aev('update', 'h9', item: hw('h9', rev: 2), rev: 2));
      expect(f.incoming?.id, 'h9');
    });

    test('delete removes the row; one that is not there changes nothing; other types are ignored', () {
      final items = [row('h1'), row('h2')];
      expect(foldAssignments(items, aev('delete', 'h1')).items.map((a) => a.id), ['h2']);
      expect(identical(foldAssignments(items, aev('delete', 'zz')).items, items), isTrue);
      expect(foldAssignments(items, ev('announcement.changed', {'id': 'h1', 'op': 'delete'})).changed, isFalse);
    });
  });

  group('foldSubmissionRows', () {
    SubmissionRow sub(String uid, {bool submitted = false, int? version, double? score, int? gradedAt, int? submittedAt}) => SubmissionRow(
      userId: uid,
      displayName: '學生$uid',
      seatNo: 1,
      submitted: submitted,
      version: version,
      score: score,
      gradedAt: gradedAt,
      submittedAt: submittedAt,
      fileId: submitted ? 'f0' : null,
      fileName: submitted ? 'a.pdf' : null,
    );

    ContentEvent sev(String op, List<Map<String, dynamic>> rows, {String id = 'h1'}) =>
        ev('submission.changed', {'course_id': 'c1', 'id': id, 'op': op, 'updated_at': 5, 'rows': rows});

    test('a hand-in marks the row submitted with its time and version, files stale, name and seat kept', () {
      final rows = [sub('u1'), sub('u2')];
      final out = foldSubmissionRows(
        rows,
        sev('submit', [
          {'user_id': 'u2', 'submitted': true, 'submitted_at': 77, 'version': 1},
        ]),
        assignmentId: 'h1',
      );
      expect(out[1].submitted, isTrue);
      expect(out[1].submittedAt, 77);
      expect(out[1].version, 1);
      expect(out[1].filesStale, isTrue);
      expect(out[1].displayName, '學生u2');
      expect(identical(out[0], rows[0]), isTrue);
    });

    test('a hand-in after a grade keeps the grade (and so reads as handed in again)', () {
      final rows = [sub('u1', submitted: true, version: 1, score: 8, gradedAt: 50, submittedAt: 40)];
      final out = foldSubmissionRows(
        rows,
        sev('submit', [
          {'user_id': 'u1', 'submitted_at': 90, 'version': 2},
        ]),
        assignmentId: 'h1',
      );
      expect(out.single.score, 8);
      expect(out.single.resubmittedAfterGrade, isTrue);
    });

    test('a grade sets score, feedback and graded time; clearing it empties them', () {
      final rows = [sub('u1', submitted: true, version: 1, submittedAt: 40)];
      final graded = foldSubmissionRows(
        rows,
        sev('grade', [
          {'user_id': 'u1', 'score': 7.5, 'feedback': '好', 'graded_at': 60},
        ]),
        assignmentId: 'h1',
      );
      expect(graded.single.score, 7.5);
      expect(graded.single.feedback, '好');
      expect(graded.single.gradedAt, 60);
      final cleared = foldSubmissionRows(
        graded,
        sev('grade', [
          {'user_id': 'u1', 'score': null, 'feedback': '', 'graded_at': null},
        ]),
        assignmentId: 'h1',
      );
      expect(cleared.single.graded, isFalse);
      expect(cleared.single.score, isNull);
    });

    test('an older version, another assignment, an unknown student and other ops change nothing (same list)', () {
      final rows = [sub('u1', submitted: true, version: 3)];
      for (final e in [
        sev('submit', [
          {'user_id': 'u1', 'version': 2, 'submitted_at': 1},
        ]),
        sev('submit', [
          {'user_id': 'u1', 'version': 4},
        ], id: 'h2'),
        sev('submit', [
          {'user_id': 'nobody', 'version': 1},
        ]),
        sev('wat', [
          {'user_id': 'u1'},
        ]),
      ]) {
        expect(identical(foldSubmissionRows(rows, e, assignmentId: 'h1'), rows), isTrue);
      }
    });
  });
}
