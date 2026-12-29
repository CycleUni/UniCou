import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/shared/paper/paper.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const large = Size(1280, 900);

Map<String, Object?> updated({bool revealed = false, bool showNames = false}) => {
  'activity_id': 'q1',
  'run_no': 1,
  'phase': 'open',
  'opened_at': 0,
  'ends_at': DateTime.now().millisecondsSinceEpoch + 60000,
  'allow_revise': false,
  'revealed': revealed,
  'show_names': showNames,
};

Future<void> openProjector(WidgetTester tester, FakeApi api, Map<String, dynamic> live) async {
  await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
  await connectLive(tester, api, activities: [live]);
  await tester.tap(find.byKey(const ValueKey('live-projector')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('choice: full screen, high contrast, live chart; the key only after reveal', (tester) async {
    final api = await signedInApi(
      activityRoutes(
        activity: activityJson(status: 'open'),
        stats: statsJson(o1: 3, o2: 1),
      ),
    );
    await openProjector(tester, api, liveActivity(withKey: true));
    expect(find.byType(ProjectorMode), findsOneWidget);
    expect(find.byKey(const ValueKey('back-to-courses')), findsNothing); // above the course shell
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'projector'});
    expect(find.byKey(const ValueKey('projector-prompt')), findsOneWidget);
    // While it takes answers: the options, how many are in (a dot each), and no word of what they chose.
    ({int filled, int total}) dots() {
      final d = tester.widget<ClassDots>(find.byKey(const ValueKey('class-dots')));
      return (filled: d.filled, total: d.total);
    }

    expect(find.text('4 / 30', findRichText: true), findsOneWidget);
    expect(dots(), (filled: 4, total: 30));
    expect(find.byKey(const ValueKey('bar-0')), findsOneWidget);
    expect(find.textContaining('票'), findsNothing);
    expect(find.byType(VoteDots), findsNothing);
    expect(find.byKey(const ValueKey('correct-0')), findsNothing);

    api.live.last.push('stats.update', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, ...statsJson(o1: 3, o2: 2)});
    await tester.pumpAndSettle();
    expect(find.text('5 / 30', findRichText: true), findsOneWidget);
    expect(dots(), (filled: 5, total: 30));
    expect(find.textContaining('票'), findsNothing);

    api.live.last.push('activity.updated', seq: 3, data: updated(revealed: true));
    await tester.pumpAndSettle();
    expect(find.text('已作答 5 / 30'), findsOneWidget);
    expect(find.text('3 票 · 60%'), findsOneWidget);
    expect(tester.widget<VoteDots>(find.byKey(const ValueKey('bar-dots-0'))).count, 3);
    final mark = find.byKey(const ValueKey('correct-0'));
    expect(find.descendant(of: mark, matching: find.text('正確答案')), findsOneWidget);
    expect(tester.getRect(mark).bottom, lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('bar-track-0'))).top));

    await tester.tap(find.byKey(const ValueKey('projector-close')));
    await tester.pumpAndSettle();
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'console'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a window dragged to every size stays the projector and tells the server once', (tester) async {
    final api = await signedInApi(
      activityRoutes(
        activity: activityJson(status: 'open'),
        stats: statsJson(o1: 3, o2: 1),
      ),
    );
    await openProjector(tester, api, liveActivity(withKey: true));
    Iterable<Object?> views() => api.live.last.sent.where((m) => m['type'] == 'view').map((m) => (m['data'] as Map)['mode']);
    final before = views().length;
    for (var i = 0; i < 6; i++) {
      for (final size in const [Size(360, 740), Size(768, 1024), Size(1440, 900)]) {
        tester.view.physicalSize = size * tester.view.devicePixelRatio;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    await tester.pumpAndSettle();
    expect(views().last, 'projector');
    expect(views().length, before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('on a phone the count is under its bar and the options keep their size', (tester) async {
    final api = await signedInApi(
      activityRoutes(
        activity: activityJson(status: 'open', revealed: true),
        stats: statsJson(o1: 3, o2: 1),
      ),
    );
    await openProjector(tester, api, liveActivity(withKey: true, revealed: true));
    tester.view.physicalSize = const Size(360, 740) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    final track = tester.getRect(find.byKey(const ValueKey('bar-track-0')));
    expect(track.height, 40, reason: 'not scaled down');
    expect(tester.getRect(find.byKey(const ValueKey('bar-count-0'))).top, greaterThanOrEqualTo(track.bottom));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quick question: title equal to the prompt and letter-only options are each shown once', (tester) async {
    final quickItem = itemJson(options: [optionJson('o1', 'A', correct: true), optionJson('o2', 'B', correct: false)]);
    final api = await signedInApi(
      activityRoutes(
        activity: {
          ...activityJson(status: 'open', revealed: true),
          'items': [quickItem],
        },
        stats: statsJson(o1: 1, o2: 3),
      ),
    );
    await openProjector(tester, api, liveActivity(withKey: true, revealed: true, items: [quickItem]));
    expect(find.text('1+1=?'), findsOneWidget, reason: 'the title repeats the prompt: shown once');
    expect(find.text('A'), findsOneWidget, reason: 'no "A A"');
    expect(find.text('B'), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsOneWidget);
    // Same track length for every option, whatever the width of its count.
    expect(
      tester.getSize(find.byKey(const ValueKey('bar-track-0'))).width,
      tester.getSize(find.byKey(const ValueKey('bar-track-1'))).width,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a key set at reveal time shows on the projector', (tester) async {
    var key = false;
    Map<String, dynamic> quickJson() => {
      ...activityJson(status: 'open', revealed: key),
      'kind': 'quick',
      'items': [
        itemJson(
          options: [
            optionJson('o1', 'A', correct: key),
            optionJson('o2', 'B', correct: false),
          ],
        ),
      ],
    };
    final api = await signedInApi({
      ...activityRoutes(activity: quickJson(), stats: statsJson(o1: 2, o2: 1)),
      'GET /activities/q1': (o) async => json(quickJson()),
    });
    await openProjector(tester, api, liveActivity(kind: 'quick'));
    expect(find.byKey(const ValueKey('correct-0')), findsNothing);

    key = true;
    api.live.last.push(
      'activity.updated',
      seq: 2,
      data: {
        ...updated(revealed: true),
        'items': [
          itemJson(options: [optionJson('o1', 'A', correct: true), optionJson('o2', 'B', correct: false)]),
        ],
      },
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('correct-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('correct-1')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle(); // what the last frame asked for
  });

  testWidgets('answer wall: projector view without names until "show names" is on (D-21)', (tester) async {
    var withNames = false;
    final api = await signedInApi({
      ...activityRoutes(
        activity: activityJson(status: 'open', type: 'text'),
        stats: statsJson(type: 'text'),
      ),
      'GET /activities/q1/responses': (o) async => json({
        'source': 'live',
        'phase': 'open',
        'anonymous': false,
        'results': [responseJson('r1', text: '很有收穫', name: withNames ? '學生甲' : null)],
        'next_cursor': null,
      }),
    });
    await openProjector(tester, api, liveActivity(type: 'text'));
    expect(api.calls('GET', '/activities/q1/responses').last.queryParameters['view'], 'projector');
    expect(find.byKey(const ValueKey('wall-r1')), findsOneWidget);
    expect(find.text('很有收穫'), findsOneWidget);
    expect(find.byKey(const ValueKey('wall-name-r1')), findsNothing);

    withNames = true;
    api.live.last.push('activity.updated', seq: 2, data: updated(showNames: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wall-name-r1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('answer wall with no answers yet: projector-size waiting text with a pointer on how to answer', (tester) async {
    final api = await signedInApi(
      activityRoutes(
        activity: activityJson(status: 'open', type: 'text'),
        stats: statsJson(type: 'text'),
      ),
    );
    await openProjector(tester, api, liveActivity(type: 'text'));
    expect(find.byKey(const ValueKey('wall-empty')), findsOneWidget);
    expect(find.text('等待作答…'), findsOneWidget);
    expect(find.textContaining('開啟 UniCou'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stopped: shows the phase instead of the countdown', (tester) async {
    final api = await signedInApi(
      activityRoutes(
        activity: activityJson(status: 'open'),
        stats: statsJson(o1: 1),
      ),
    );
    await openProjector(tester, api, liveActivity(withKey: true));
    expect(find.byKey(const ValueKey('countdown')), findsWidgets);
    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-phase')), findsOneWidget);
    expect(find.text('結算中…'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('a dropped socket shows the reconnecting badge and keeps the last data on screen', (tester) async {
    final api = await signedInApi(
      activityRoutes(
        activity: activityJson(status: 'open'),
        stats: statsJson(o1: 3, o2: 1),
      ),
    );
    await openProjector(tester, api, liveActivity(withKey: true));
    expect(find.byKey(const ValueKey('projector-status')), findsNothing);
    api.live.last.serverClose(1006);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('projector-status')), findsOneWidget);
    expect(find.textContaining('重新連線中…'), findsOneWidget);
    expect(find.textContaining('最後更新'), findsOneWidget);
    expect(find.text('4 / 30', findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed refresh is shown, not swallowed, and clears once a fetch works again', (tester) async {
    var fail = false;
    final routes = activityRoutes(
      activity: activityJson(status: 'open'),
      stats: statsJson(o1: 3, o2: 1),
    );
    final api = await signedInApi({
      ...routes,
      'GET /activities/q1/stats': (o) async => fail ? FakeResponse.error(500, 'server.error') : routes['GET /activities/q1/stats']!(o),
    });
    await openProjector(tester, api, liveActivity(withKey: true));
    expect(find.byKey(const ValueKey('projector-status')), findsNothing);
    fail = true;
    api.live.last.push('activity.updated', seq: 2, data: updated(revealed: true));
    await tester.pumpAndSettle();
    expect(find.textContaining('更新失敗'), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsOneWidget);
    fail = false;
    api.live.last.push('activity.updated', seq: 3, data: updated(revealed: false));
    api.live.last.push('activity.updated', seq: 4, data: updated(revealed: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-status')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
