import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../a11y/accessibility_test.dart' show expectAccessible;
import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';
import '../live/review_test.dart' show reviewJson;

Map<String, Object?> option(
  String id,
  String label, {
  bool correct = false,
  int count = 10,
  List<String> flags = const [],
  bool groups = true,
}) => {
  'option_id': id,
  'label': label,
  'is_correct': correct,
  'count': count,
  'share': count / 20,
  'upper_share': groups ? (correct ? 0.2 : 0.8) : null,
  'lower_share': groups ? (correct ? 0.6 : 0.4) : null,
  'flags': flags,
};

Map<String, Object?> item(
  String id, {
  String status = 'ok',
  List<String> flags = const [],
  List<Object> options = const [],
  int respondents = 20,
  double? discrimination,
  String? unavailable,
  String type = 'single',
}) => {
  'item_id': id,
  'sort': 0,
  'type': type,
  'prompt': '題目 $id',
  'status': status,
  'respondent_count': respondents,
  'answered_count': respondents,
  'blank_count': 0,
  'other_count': 0,
  'correct_count': status == 'ok' ? 5 : null,
  'correct_rate': status == 'ok' ? 0.25 : null,
  'discrimination': discrimination,
  'discrimination_unavailable': unavailable,
  'group_size': discrimination == null ? null : 5,
  'options': options,
  'flags': flags,
};

Map<String, Object?> analysisJson() => {
  'activity_id': 'q1',
  'run_no': 2,
  'kind': 'exam',
  'respondent_count': 20,
  'thresholds': {'min_respondents': 10, 'min_respondents_discrimination': 20, 'min_items_discrimination': 4},
  'items': [
    item('fine', discrimination: 0.5),
    item('easy', flags: ['too_easy'], unavailable: 'no_spread'),
    item(
      'miskey',
      flags: ['too_hard', 'negative_discrimination', 'possible_miskey'],
      discrimination: -0.4,
      options: [
        option('o1', '甲選項', correct: true, count: 5),
        option('o2', '乙選項', count: 15, flags: ['attracts_strong', 'possible_miskey']),
      ],
    ),
    item('few', status: 'insufficient_data', respondents: 4, unavailable: 'too_few_respondents'),
    item('open', status: 'not_scored', type: 'text'),
    item('short', unavailable: 'too_few_items', flags: ['unused_distractor']),
    item('small', unavailable: 'too_few_respondents', respondents: 12),
  ],
};

Future<FakeApi> staff(Future<FakeResponse> Function(RequestOptions o) analysis) =>
    signedInApi({...activityRoutes(activity: activityJson(status: 'closed')), 'GET /activities/q1/item-analysis': analysis});

const page = '/courses/c1/activities/q1/item-analysis';

Finder card(String id) => find.byKey(ValueKey('analysis-item-$id'));

void main() {
  testWidgets('questions to check come first, in plain words; every other state says why', (tester) async {
    final api = await staff((o) async => json(analysisJson()));
    await bootApp(tester, api, location: page, size: const Size(900, 3000));
    expect(find.text('7 題中有 3 題建議檢查'), findsOneWidget);
    expect(find.textContaining('另有 1 題作答人數不足'), findsOneWidget);
    // Most serious first (wrong key, then unused option, then too easy), then the rest in order.
    final order = ['miskey', 'short', 'easy', 'fine', 'few', 'open', 'small'];
    final tops = [for (final id in order) tester.getTopLeft(card(id)).dy];
    expect(tops, [...tops]..sort());
    expect(find.text('正確答案可能設錯了'), findsOneWidget);
    expect(find.text('難度偏高：答對率低於 30%'), findsOneWidget);
    expect(find.text('太簡單：超過九成答對'), findsOneWidget);
    expect(find.text('沒有發現問題'), findsNWidgets(2));
    expect(find.textContaining('至少需要 10 人，這題只有 4 人'), findsOneWidget);
    expect(find.textContaining('沒有設定正確答案'), findsOneWidget);
    expect(find.textContaining('大家在其他題的成績完全一樣'), findsOneWidget);
    expect(find.textContaining('每人至少要有 4 題'), findsOneWidget);
    expect(find.textContaining('至少需要 20 人作答，目前 12 人'), findsOneWidget);
    // No codes on screen.
    for (final code in ['too_hard', 'possible_miskey', 'no_spread', 'not_scored', 'insufficient_data']) {
      expect(find.textContaining(code), findsNothing);
    }
  });

  testWidgets('a question opens to the options with the strong and weak groups', (tester) async {
    final api = await staff((o) async => json(analysisJson()));
    await bootApp(tester, api, location: page, size: const Size(900, 3000));
    expect(find.text('甲選項'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('analysis-toggle-miskey')));
    await tester.pumpAndSettle();
    expect(find.text('甲選項'), findsOneWidget);
    expect(find.text('正確答案'), findsOneWidget);
    expect(find.text('全班 75% 選這個（15 人）'), findsOneWidget);
    expect(find.text('高分組 80%、低分組 40%'), findsOneWidget);
    expect(find.text('高分組選它的比正確答案還多'), findsOneWidget);
    expect(find.text('高分組的答對率比低分組低 40 個百分點。'), findsOneWidget);
    // Too few respondents: nothing to open.
    expect(find.byKey(const ValueKey('analysis-toggle-few')), findsNothing);
  });

  testWidgets('accessibility guidelines, details open', (tester) async {
    final handle = tester.ensureSemantics();
    final api = await staff((o) async => json(analysisJson()));
    await bootApp(tester, api, location: page, size: const Size(390, 3000));
    await tester.tap(find.byKey(const ValueKey('analysis-toggle-miskey')));
    await tester.pumpAndSettle();
    await expectAccessible(tester);
    handle.dispose();
  });

  testWidgets('filter: only the questions to check', (tester) async {
    final api = await staff((o) async => json(analysisJson()));
    await bootApp(tester, api, location: page, size: const Size(900, 3000));
    await tester.tap(find.byKey(const ValueKey('analysis-filter-flagged')));
    await tester.pumpAndSettle();
    expect(card('miskey'), findsOneWidget);
    expect(card('fine'), findsNothing);
    expect(card('few'), findsNothing);
  });

  for (final (code, text) in [
    ('live.errStillOpen', '此題目還在作答中'),
    ('live.errSettling', '正在整理作答結果'),
    ('live.errNotClosed', '此題目目前沒有已結束的作答'),
  ]) {
    testWidgets('$code is a state with a reload, not an error', (tester) async {
      var ready = false;
      final api = await staff((o) async => ready ? json(analysisJson()) : FakeResponse.error(409, code));
      await bootApp(tester, api, location: page);
      expect(find.byKey(const ValueKey('analysis-not-ready')), findsOneWidget);
      expect(find.textContaining(text), findsOneWidget);
      ready = true;
      await tester.tap(find.byKey(const ValueKey('analysis-refresh')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('analysis-summary')), findsOneWidget);
    });
  }

  testWidgets('a narrow phone at 200% text: no overflow, open details included', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = await staff((o) async => json(analysisJson()));
    await bootApp(tester, api, location: page, size: const Size(320, 640));
    final list = find.byType(Scrollable).last;
    final toggle = find.byKey(const ValueKey('analysis-toggle-miskey'));
    await tester.scrollUntilVisible(toggle, 200, scrollable: list);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(card('small'), 300, scrollable: list);
    expect(tester.takeException(), isNull);
  });

  testWidgets('entry from the results page, only for the current run', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(activity: activityJson(status: 'closed')),
      'GET /activities/q1/review': (o) async => json(reviewJson(runNo: int.tryParse('${o.queryParameters['run_no'] ?? 2}') ?? 2)),
      'GET /activities/q1/item-analysis': (o) async => json(analysisJson()),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/review', size: const Size(900, 1400));
    await tester.tap(find.byKey(const ValueKey('review-run')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 1 輪').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('review-item-analysis')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('review-run')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 2 輪').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('review-item-analysis')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('analysis-summary')), findsOneWidget);
  });

  testWidgets('entry from the exam statistics', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
      'GET /activities/q1/item-analysis': (o) async => json(analysisJson()),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(900, 2000));
    await tester.tap(find.byKey(const ValueKey('exam-item-analysis')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('analysis-summary')), findsOneWidget);
  });
}
