import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> reviewJson({int runNo = 2, bool anonymous = false, bool group = false}) => {
  'activity': {
    ...activityJson(status: 'closed', anonymous: anonymous),
    'kind': 'set',
    'answer_mode': group ? 'group' : 'individual',
    'run_no': 2,
    'items': [setItemJson('a1', prompt: '第一題'), setItemJson('a2', prompt: '第二題')],
  },
  'run_no': runNo,
  'current_run_no': 2,
  'source': 'd1',
  'answer_mode': group ? 'group' : 'individual',
  'item_count': 2,
  'keyed_item_count': 2,
  'respondent_count': group ? 1 : 2,
  'roster_count': 3,
  if (group) ...{
    'group_count': 2,
    'groups': [
      {
        'group_id': 'g1',
        'group_name': '第一組',
        'member_ids': ['s1', 's2'],
        'answered': true,
        'answered_items': 2,
        'correct_items': 1,
      },
      {
        'group_id': 'g2',
        'group_name': '第二組',
        'member_ids': ['s3'],
        'answered': false,
        'answered_items': 0,
        'correct_items': 0,
      },
    ],
  },
  'stats': {
    'answered_count': 2,
    'roster_count': 3,
    'items': [
      {
        'item_id': 'a1',
        'type': 'single',
        'answered_count': 2,
        'option_counts': {'a1a': 2, 'a1b': 0},
        'correct_count': 2,
      },
      {
        'item_id': 'a2',
        'type': 'single',
        'answered_count': 2,
        'option_counts': {'a2a': 1, 'a2b': 1},
        'correct_count': 1,
      },
    ],
  },
  'score_distribution': [
    {'correct': 0, 'count': 0},
    {'correct': 1, 'count': 1},
    {'correct': 2, 'count': 1},
  ],
  'students': anonymous
      ? null
      : [
          {
            'user_id': 's1',
            'display_name': '學生甲',
            'seat_no': 1,
            'student_no': 'B1',
            if (group) 'group_id': 'g1',
            'answered': true,
            'answered_items': 2,
            'correct_items': 2,
          },
          {
            'user_id': 's3',
            'display_name': '學生丙',
            'seat_no': 3,
            'student_no': 'B3',
            if (group) 'group_id': 'g2',
            'answered': false,
            'answered_items': 0,
            'correct_items': 0,
          },
        ],
};

Future<FakeApi> api(Future<FakeResponse> Function(RequestOptions o) review) =>
    signedInApi({...activityRoutes(activity: activityJson(status: 'closed')), 'GET /activities/q1/review': review});

void main() {
  testWidgets('review: respondents, score distribution, items with the key, students; earlier runs (T-LIVE-11)', (tester) async {
    final a = await api((o) async => json(reviewJson(runNo: int.tryParse('${o.queryParameters['run_no'] ?? 2}') ?? 2)));
    await bootApp(tester, a, location: '/courses/c1/activities/q1/review', size: const Size(900, 1400));
    expect(find.text('已作答 2 / 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('score-distribution')), findsOneWidget);
    expect(find.text('答對 2 / 2'), findsWidgets);
    expect(find.text('第一題'), findsOneWidget);
    expect(find.text('第二題'), findsOneWidget);
    expect(find.byKey(const ValueKey('review-student-s1')), findsOneWidget);
    expect(find.text('未作答'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('review-run')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 1 輪').last);
    await tester.pumpAndSettle();
    expect(a.calls('GET', '/activities/q1/review').last.queryParameters['run_no'], 1);
  });

  testWidgets('review of a group activity lists groups; an anonymous one lists nobody', (tester) async {
    var anonymous = false;
    final a = await api((o) async => json(reviewJson(group: !anonymous, anonymous: anonymous)));
    await bootApp(tester, a, location: '/courses/c1/activities/q1/review', size: const Size(900, 1400));
    expect(find.text('已作答 1 / 2 組'), findsOneWidget);
    expect(find.byKey(const ValueKey('review-group-g1')), findsOneWidget);
    expect(find.text('學生甲'), findsOneWidget);
    expect(find.text('答對 1 / 2'), findsWidgets);

    anonymous = true;
    await tester.pumpWidget(const SizedBox());
    await bootApp(tester, a, location: '/courses/c1/activities/q1/review', size: const Size(900, 1400));
    expect(find.byKey(const ValueKey('review-anonymous')), findsOneWidget);
  });

  testWidgets('question bank on a wide window: export is a button, copy, clear and delete in the menu', (tester) async {
    final a = await signedInApi({...activityRoutes(activity: activityJson(status: 'closed'))});
    await bootApp(tester, a, location: '/courses/c1/activities/q1', size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('act-export')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-delete')), findsNothing);
    expect(find.byKey(const ValueKey('act-reset')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('act-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-delete')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-reset')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-export')), findsOneWidget, reason: 'the button only, not again in the menu');
  });

  testWidgets('review while still open: the server message', (tester) async {
    final a = await api((o) async => FakeResponse.error(409, 'live.errStillOpen'));
    await bootApp(tester, a, location: '/courses/c1/activities/q1/review');
    expect(find.text('題目仍在進行中，請先停止'), findsOneWidget);
  });

  testWidgets('question bank: a closed question offers review and export, clear records in the menu', (tester) async {
    final a = await signedInApi({
      ...activityRoutes(activity: activityJson(status: 'closed')),
      'GET /activities/q1/review': (o) async => json(reviewJson()),
    });
    await bootApp(tester, a, location: '/courses/c1/activities/q1');
    // The status sits beside the page title.
    expect(find.descendant(of: find.byType(UTopBar), matching: find.byKey(const ValueKey('act-status'))), findsOneWidget);
    expect(find.descendant(of: find.byType(UTopBar), matching: find.text('已結束')), findsOneWidget);
    // Phone: export is a button here too (same place as on a wide window); clear records is in the "more" menu.
    expect(find.byKey(const ValueKey('act-export')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-reset')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('act-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-export')), findsOneWidget, reason: 'the button only, not again in the menu');
    expect(find.byKey(const ValueKey('act-reset')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-duplicate')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape); // close the menu
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-review')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('score-distribution')), findsOneWidget);
  });
}
