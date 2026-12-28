import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/questions/question_set_models.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'questions_test.dart' show SetBackend, choice, l10nZh, saves, tapKey;

/// Practice history of a question set (SDD §22.99).
Map<String, Object?> _round(int i, {bool onlyWrong = false, String via = 'app'}) => {
  'id': 'r$i',
  'at': DateTime(2026, 12, i + 1, 9, 30).millisecondsSinceEpoch,
  'scored': 10,
  'right': i,
  'only_wrong': onlyWrong,
  'via': via,
};

void main() {
  test('a round is in the history once, newest first', () {
    PracticeRound r(String id, int at) => PracticeRound(id: id, at: at, scored: 3, right: 2);
    final merged = mergeHistory([r('b', 2), r('a', 1)], [r('b', 2), r('c', 3)]);
    expect(merged.map((e) => e.id), ['c', 'b', 'a']);
    expect(merged.first.percent, 67);
  });

  testWidgets('a finished round is sent and is on the page of the set at once', (tester) async {
    final b = SetBackend(items: [choice('q1', '第一題'), choice('q2', '第二題')]);
    final api = await signedInApi({...courseRoutes(), ...b.routes()});
    await bootApp(tester, api, location: '/questions/s1');
    expect(find.text(l10nZh.qsetHistory), findsNothing);
    await tapKey(tester, 'qset-practice-all');
    await tapKey(tester, 'qprac-option-q1-a');
    await tapKey(tester, 'qprac-check');
    await tapKey(tester, 'qprac-next');
    await tapKey(tester, 'qprac-skip');
    await tapKey(tester, 'qprac-done');
    expect(api.calls('PUT', saves), hasLength(1));
    // The skipped question does not count.
    expect(b.history.single, containsPair('scored', 1));
    expect(find.text(l10nZh.qsetHistoryScore(1, 1, 100)), findsOneWidget);
  });

  testWidgets('leaving half way records what was answered', (tester) async {
    final b = SetBackend(items: [choice('q1', '第一題'), choice('q2', '第二題')]);
    final api = await signedInApi({...courseRoutes(), ...b.routes()});
    await bootApp(tester, api, location: '/questions/s1');
    await tapKey(tester, 'qset-practice-all');
    await tapKey(tester, 'qprac-option-q1-b');
    await tapKey(tester, 'qprac-check');
    await tester.tap(find.byType(UBackButton));
    await tester.pumpAndSettle();
    expect(b.history.map((r) => (r['scored'], r['right'])), [(1, 0)]);
    expect(find.text(l10nZh.qsetHistoryScore(0, 1, 0)), findsOneWidget);
  });

  testWidgets('three rounds are shown, the others on request; what they were is said', (tester) async {
    final b = SetBackend(
      history: [
        _round(5, onlyWrong: true, via: 'mcp'),
        for (var i = 4; i > 0; i--) _round(i),
      ],
    );
    final api = await signedInApi({...courseRoutes(), ...b.routes()});
    await bootApp(tester, api, location: '/questions/s1');
    Finder rows() => find.descendant(of: find.byKey(const ValueKey('qset-history')), matching: find.byType(UListRow));
    expect(rows(), findsNWidgets(3));
    expect(find.textContaining('${l10nZh.qsetHistoryOnlyWrong} · ${l10nZh.qsetHistoryViaAi}'), findsOneWidget);
    await tapKey(tester, 'qset-history-all');
    expect(rows(), findsNWidgets(5));
    await tapKey(tester, 'qset-history-all');
    expect(rows(), findsNWidgets(3));
  });
}
