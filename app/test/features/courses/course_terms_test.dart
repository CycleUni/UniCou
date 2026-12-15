import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/courses/course_terms.dart';

/// Asia/Taipei wall clock → epoch ms.
int taipei(int y, int m, int d, [int h = 0, int min = 0]) => DateTime.utc(y, m, d, h - 8, min).millisecondsSinceEpoch;

void main() {
  test('this term and the next, the way schools name them (same rule as the backend)', () {
    final dec = CourseTerms.at(taipei(2026, 12, 15, 12));
    expect([dec.current, dec.next], ['115-1', '115-2']);
    final jan = CourseTerms.at(taipei(2027, 1, 31, 23, 59));
    expect([jan.current, jan.next], ['115-1', '115-2']);
    final feb = CourseTerms.at(taipei(2027, 2, 1));
    expect([feb.current, feb.next], ['115-2', '116-1']);
    final aug = CourseTerms.at(taipei(2027, 8, 1));
    expect([aug.current, aug.next], ['116-1', '116-2']);
    final jul = CourseTerms.at(taipei(2027, 7, 31, 23, 59));
    expect([jul.current, jul.next], ['115-2', '116-1']);
  });

  test("editing keeps the course's own term on offer", () {
    const t = CourseTerms('115-1', '115-2');
    expect(t.choicesFor(null), ['115-1', '115-2']);
    expect(t.choicesFor('115-2'), ['115-1', '115-2']);
    expect(t.choicesFor('114-2'), ['114-2', '115-1', '115-2']);
    expect(t.choicesFor('1151'), ['1151', '115-1', '115-2']);
  });
}
