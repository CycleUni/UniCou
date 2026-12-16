import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/courses/course_terms.dart';

import '../../helpers/course_fixtures.dart';

void main() {
  test("editing keeps the course's own term on offer", () {
    const t = RegionTerms(
      id: 'tw',
      current: Term(code: '115-1', startsAt: 0, endsAt: 1),
      next: Term(code: '115-2', startsAt: 1, endsAt: 2),
    );
    expect(t.choicesFor(null), ['115-1', '115-2']);
    expect(t.choicesFor('115-2'), ['115-1', '115-2']);
    expect(t.choicesFor('114-2'), ['114-2', '115-1', '115-2']);
    expect(t.choicesFor('1151'), ['1151', '115-1', '115-2']);
  });

  test('a calendar by id, the default one for an unknown id', () {
    final choices = TermChoices.fromJson(termChoicesJson(region: 'us'));
    expect(choices.of('jp').current.code, '2026-2');
    expect(choices.of(null).id, 'us');
    expect(choices.of('mars').id, 'us');
  });
}
