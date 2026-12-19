// "作答名單（n）" and the question bank's "n 人作答" count people, not answer rows: a five-question paper answered by
// 28 students has 140 rows.
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/live/live_console.dart';

ResponseEntry row(String item, {String? user, String? group}) =>
    ResponseEntry(id: '$item-$user-$group', itemId: item, answer: const Answer(), userId: user, groupId: group);

void main() {
  test('a paper lists each student once per question; the count is the students', () {
    final rows = [
      for (final s in ['s1', 's2', 's3']) ...[
        for (final i in ['i1', 'i2', 'i3', 'i4', 'i5']) row(i, user: s),
      ],
    ];
    expect(rows, hasLength(15));
    expect(respondentCount(rows), 3);
  });

  test('a group activity counts groups, whoever of the group sent the answer', () {
    final rows = [row('i1', user: 's1', group: 'g1'), row('i2', user: 's2', group: 'g1'), row('i1', user: 's3', group: 'g2')];
    expect(respondentCount(rows, group: true), 2);
    expect(respondentCount(rows), 3);
  });

  test('anonymous rows carry no id: the question with the most answers stands in', () {
    final rows = [row('i1'), row('i1'), row('i1'), row('i2'), row('i2')];
    expect(respondentCount(rows), 3);
    expect(respondentCount(const []), 0);
  });

  test('the activity list reads submission_count beside response_count', () {
    final a = Activity.fromJson({
      'id': 'e1',
      'course_id': 'c1',
      'kind': 'exam',
      'title': '小考',
      'status': 'closed',
      'response_count': 138,
      'submission_count': 28,
      'items': const <Object>[],
    });
    expect(a.responseCount, 138);
    expect(a.submissionCount, 28);
  });
}
