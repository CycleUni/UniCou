import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/projector_scale.dart';
import 'package:unicou_app/shared/projector/projector_shell.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../shared/projector/projector_shell_test.dart' show projectorSizes;
import '../peer/peer_fixtures.dart';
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

  testWidgets('a question whose time ran out while still open shows one still "time\'s up" in the top bar, on every shape', (tester) async {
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

  /// A single-choice question with [n] options, on the projector at [size]: revealed, or still [answering].
  Future<void> manyOptions(WidgetTester tester, int n, Size size, {bool answering = false}) async {
    final item = itemJson(options: [for (var i = 0; i < n; i++) optionJson('o$i', '選項 ${i + 1}')]);
    final a = await signedInApi(
      activityRoutes(
        list: [activityRow()],
        activity: {
          ...activityJson(status: 'open', revealed: !answering),
          'items': [item],
        },
        stats: statsJson(o1: 3, o2: 1),
      ),
    );
    await bootApp(tester, a, location: '/courses/c1/live/q1/projector', size: size, settle: false);
    await connectLive(
      tester,
      a,
      activities: [
        liveActivity(items: [item], revealed: !answering),
      ],
    );
    await tester.pumpAndSettle();
  }

  testWidgets('while the class answers, the options and everyone’s dots fit every shape', (tester) async {
    for (final e in projectorSizes.entries) {
      for (final n in [2, 4, 12]) {
        await manyOptions(tester, n, e.value, answering: true);
        expect(tester.takeException(), isNull, reason: '${e.key} $n');
        final dots = tester.getRect(find.byKey(const ValueKey('class-dots')));
        final figure = tester.getRect(find.byKey(const ValueKey('projector-answered')));
        expect(dots.bottom, lessThanOrEqualTo(e.value.height), reason: '${e.key} $n');
        expect(figure.right, lessThanOrEqualTo(e.value.width), reason: '${e.key} $n');
        expect(dots.overlaps(figure), isFalse, reason: '${e.key} $n');
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('many options go into columns instead of shrinking away: every row stays on screen at a readable size', (tester) async {
    for (final e in projectorSizes.entries) {
      await manyOptions(tester, 12, e.value);
      expect(tester.takeException(), isNull, reason: e.key);
      final columns = find.byKey(const ValueKey('vote-bars')).evaluate().length;
      expect(columns, greaterThanOrEqualTo(1), reason: e.key);
      // Every option has its row, letter and bar, in order across the columns.
      for (var i = 0; i < 12; i++) {
        expect(find.byKey(ValueKey('bar-track-$i')), findsOneWidget, reason: '${e.key} option $i');
      }
      final scrolls = find.descendant(of: find.byType(ProjectorShell), matching: find.byType(Scrollable)).evaluate().isNotEmpty;
      final inset = projectorSafeInsets(e.value);
      for (final i in [0, 11]) {
        final r = tester.getRect(find.byKey(ValueKey('bar-track-$i')));
        expect(r.right, lessThanOrEqualTo(e.value.width - inset.right + 0.5), reason: '${e.key} $i');
        if (scrolls) {
          // The last resort when the width has no room for columns: rows at full size, paged by the keys.
          expect(r.height, 40, reason: '${e.key}: scrolling rows are not shrunk');
        } else {
          expect(r.bottom, lessThanOrEqualTo(e.value.height + 0.5), reason: '${e.key} $i');
          expect(r.height, greaterThanOrEqualTo(40 * 0.69), reason: '${e.key}: bars keep at least ~70% of their height');
        }
      }
      if (e.value.width > e.value.height * 1.5) {
        expect(scrolls, isFalse, reason: '${e.key}: a wide screen takes 12 options without scrolling');
      }
      // The tracks of one column are the same length.
      expect(
        tester.getSize(find.byKey(const ValueKey('bar-track-0'))).width,
        tester.getSize(find.byKey(const ValueKey('bar-track-1'))).width,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('12 options on a 16:9 projector use more than one column; 3 options stay in one', (tester) async {
    await manyOptions(tester, 12, const Size(1280, 720));
    expect(find.byKey(const ValueKey('vote-bars')).evaluate().length, greaterThan(1));
    await tester.pumpWidget(const SizedBox());
    await manyOptions(tester, 3, const Size(1280, 720));
    expect(find.byKey(const ValueKey('vote-bars')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an absurd number of options scrolls at full size rather than shrinking below the floor', (tester) async {
    await manyOptions(tester, 60, const Size(1920, 1080));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('vote-bars')).evaluate().length, greaterThanOrEqualTo(2));
    expect(find.descendant(of: find.byType(ProjectorShell), matching: find.byType(Scrollable)), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('bar-track-0'))).height, 40);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('peer projector (presenting, and the ranking after it ended) fits every shape', (tester) async {
    for (final e in projectorSizes.entries) {
      for (final closed in [false, true]) {
        final a = await signedInApi(
          peerStaffRoutes(
            results: closed ? peerResultsJson(phase: 'closed') : peerResultsJson(current: [peerTarget('g2', '第二組')]),
          ),
        );
        await bootApp(tester, a, location: '/courses/c1/live/p1', size: e.value, settle: false);
        await connectLive(
          tester,
          a,
          activities: [
            closed ? livePeerJson(phase: 'closed') : livePeerJson(targets: [peerTarget('g2', '第二組')]),
          ],
        );
        await tester.tap(find.byKey(const ValueKey('live-projector')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '${e.key} closed=$closed');
        expect(find.byKey(const ValueKey('projector-reviewers')), findsOneWidget, reason: '${e.key} closed=$closed');
        expect(
          find.byKey(closed ? const ValueKey('peer-result-g:g2') : const ValueKey('projector-peer-later')),
          findsOneWidget,
          reason: '${e.key} closed=$closed',
        );
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('a multi-item set (item numbers, count lines, countdown) fits every shape', (tester) async {
    final items = [setItemJson('a1', prompt: '第一題'), setItemJson('a2', prompt: '第二題')];
    for (final e in projectorSizes.entries) {
      final a = await signedInApi(
        activityRoutes(
          activity: {
            ...activityJson(status: 'open'),
            'kind': 'set',
            'title': '小考',
            'items': items,
          },
          stats: {
            'answered_count': 4,
            'roster_count': 30,
            'items': [
              {
                'item_id': 'a1',
                'type': 'single',
                'answered_count': 4,
                'option_counts': {'a1a': 3, 'a1b': 1},
                'correct_count': null,
              },
            ],
          },
        ),
      );
      await bootApp(tester, a, location: '/courses/c1/live/q1/projector', size: e.value, settle: false);
      await connectLive(
        tester,
        a,
        activities: [liveActivity(kind: 'set', items: items)],
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: e.key);
      expect(find.byKey(const ValueKey('projector-item-nav')), findsOneWidget, reason: e.key);
      expect(find.byKey(const ValueKey('countdown')), findsOneWidget, reason: e.key);
      expect(find.byKey(const ValueKey('projector-prompt')), findsOneWidget, reason: e.key);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
