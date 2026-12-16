import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';
import 'grading_test.dart' show staffApi, tapKey, typeIn;

Finder _prefixed(String prefix) => find.byWidgetPredicate((w) {
  final k = w.key;
  return k is ValueKey<String> && k.value.startsWith(prefix);
});

void main() {
  testWidgets('a group score is a draft: hand grades stay, it can be undone and overridden, only Save sends it', (tester) async {
    final bulks = <Map<String, dynamic>>[];
    final api = await staffApi({
      'GET /activities/q1/responses': (o) async => json({
        'source': 'd1',
        'phase': 'closed',
        'anonymous': false,
        'results': [
          gradeRow('r1', text: '植物行光合作用製造養分', score: 1, rev: 1, graded: true),
          gradeRow('r2', user: 's2', name: '學生乙', text: '植物透過光合作用製造養分'),
          gradeRow('r3', user: 's3', name: '學生丙', text: '光合作用可以讓植物製造養分'),
          gradeRow('r4', user: 's4', name: '學生丁', text: '我不知道耶'),
        ],
        'next_cursor': null,
      }),
      'POST /activities/q1/grades:bulk': (o) async {
        bulks.add(bodyOf(o));
        return json({'item_id': 'i2', 'points': 5, 'updated': 0, 'results': <Object>[], 'conflicts': <Object>[]});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(900, 2400));
    await tapKey(tester, 'grading-grouped');
    await tester.tap(_prefixed('cluster-expand-'));
    await tester.pumpAndSettle();
    String score(String id) => tester.widget<UTextField>(find.byKey(ValueKey('grade-$id'))).controller!.text;
    Future<void> fill(String value) async {
      await tester.enterText(_prefixed('cluster-score-'), value);
      await tester.pump();
      await tester.tap(_prefixed('cluster-fill-'));
      await tester.pumpAndSettle();
    }

    await fill('4');
    expect([score('r1'), score('r2'), score('r3'), score('r4')], ['1', '4', '4', '']);
    expect(find.text('已填入 2 則草稿，保留原分數 1 則'), findsOneWidget);
    expect(bulks, isEmpty);

    await tapKey(tester, 'cluster-undo');
    expect([score('r2'), score('r3')], ['', '']);

    // One student's own score is typed first: filling the group leaves it alone.
    await typeIn(tester, 'grade-r3', '2');
    await fill('5');
    expect([score('r2'), score('r3')], ['5', '2']);
    expect(bulks, isEmpty);

    await tapKey(tester, 'grading-save');
    expect(bulks.single['grades'], [
      {'response_id': 'r2', 'score': 5.0, 'rev': 0},
      {'response_id': 'r3', 'score': 2.0, 'rev': 0},
    ]);
  });
}
