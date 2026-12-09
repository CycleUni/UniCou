import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/projector_scale.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../shared/projector/projector_shell_test.dart' show projectorSizes;
import 'qa_wall_test.dart' show question;

/// Every projector page must fit a 16:9, a 4:3 and an upright screen without overflowing (an overflow throws in
/// a test) and, for the pages whose content has a fixed size, without a scrollbar to reach any of it.
void main() {
  Future<FakeApi> api() => signedInApi({
    ...activityRoutes(
      list: [activityRow()],
      activity: activityJson(status: 'open'),
      stats: statsJson(o1: 3, o2: 1),
    ),
  });

  testWidgets('choice question: prompt, count and bars fit every shape', (tester) async {
    for (final e in projectorSizes.entries) {
      final a = await api();
      await bootApp(tester, a, location: '/courses/c1/live/q1/projector', size: e.value, settle: false);
      await connectLive(tester, a, activities: [liveActivity()]);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: e.key);
      expect(find.byKey(const ValueKey('projector-prompt')), findsOneWidget, reason: e.key);
      expect(find.byKey(const ValueKey('vote-bars')), findsOneWidget, reason: e.key);
      final inset = projectorSafeInsets(e.value);
      final bars = tester.getRect(find.byKey(const ValueKey('vote-bars')));
      expect(bars.right, lessThanOrEqualTo(e.value.width - inset.right + 0.5), reason: e.key);
      expect(bars.bottom, lessThanOrEqualTo(e.value.height - inset.bottom + 0.5), reason: e.key);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Q&A wall and class feedback fit every shape', (tester) async {
    for (final e in projectorSizes.entries) {
      final a = await api();
      await bootApp(tester, a, location: '/courses/c1/live/qa-projector', size: e.value, settle: false);
      await connectLive(tester, a);
      a.live.last.push('qa.state', seq: 2, data: {'open': true, 'opened_at': 0, 'cleared': false});
      a.live.last.push('qa.question', seq: 3, data: question('a', text: '少讚', votes: 1, staff: true));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'qa ${e.key}');
      expect(find.text('少讚'), findsOneWidget, reason: 'qa ${e.key}');
      await tester.pumpWidget(const SizedBox());

      final b = await api();
      await bootApp(tester, b, location: '/courses/c1/live/feedback', size: e.value, settle: false);
      await connectLive(tester, b);
      b.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
      b.live.last.push(
        'feedback.update',
        seq: 3,
        data: {
          'round': 1,
          'counts': {'ok': 1, 'lost': 1, 'fast': 0, 'slow': 0},
          'responders': 2,
          'point': {
            'at': 0,
            'counts': {'ok': 1, 'lost': 1},
          },
        },
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'feedback ${e.key}');
      expect(find.byKey(const ValueKey('feedback-row-ok')), findsOneWidget, reason: 'feedback ${e.key}');
      expect(find.byKey(const ValueKey('feedback-trend')), findsOneWidget, reason: 'feedback ${e.key}');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a question whose time ran out while still open shows one still "時間到" in the top bar, on every shape', (tester) async {
    for (final e in projectorSizes.entries) {
      final a = await api();
      await bootApp(tester, a, location: '/courses/c1/live/q1/projector', size: e.value, settle: false);
      await connectLive(tester, a, activities: [liveActivity(endsAt: DateTime.now().millisecondsSinceEpoch - 1000)]);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: e.key);
      expect(find.text('時間到'), findsOneWidget, reason: e.key);
      expect(find.text('00:00'), findsNothing, reason: e.key);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
