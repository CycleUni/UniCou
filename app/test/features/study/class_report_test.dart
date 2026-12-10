import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> entry(String id, int minute, double correct) => {
  'activity_id': id,
  'title': id,
  'minute': minute,
  'answered': 8,
  'participation_rate': 0.8,
  'correct_rate': correct,
  'suppressed': false,
};

void main() {
  testWidgets('staff: the session summary, its timeline, the misconceptions and the pre/post gain', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = await signedInApi({
      ...activityRoutes(
        role: 'owner',
        activity: activityJson(status: 'closed'),
      ),
      'GET /courses/c1/class-sessions': (o) async => json({
        'items': [
          {'id': 's1', 'date': '2026-12-10', 'activity_count': 2},
        ],
      }),
      'GET /courses/c1/class-sessions/s1/report': (o) async => json({
        'students': 10,
        'participation_rate': 0.8,
        'correct_rate': 0.5,
        'timeline': [entry('前測', 0, 0.25), entry('後測', 10, 0.75)],
        'misconceptions': [
          {'label': '混淆', 'picks': 7},
        ],
      }),
      'GET /courses/c1/learning-gain': (o) async =>
          json({'status': 'ok', 'matched': 6, 'pre_rate': 0.25, 'post_rate': 0.75, 'gain': 0.6667}),
    });
    await bootApp(tester, api, location: '/courses/c1/stats/class-report');
    await tester.pumpAndSettle();

    expect(find.text('參與率 80% · 答對率 50% · 全班 10 人'), findsOneWidget);
    expect(find.text('第 10 分鐘 · 後測'), findsOneWidget);
    expect(find.text('1. 混淆 · 被選 7 次'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('gain-pre')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('0′ 前測').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gain-post')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10′ 後測').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('25% → 75%'), findsOneWidget);
    expect(find.textContaining('67%'), findsOneWidget);
  });
}
