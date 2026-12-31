// How often the teacher's screens read the answers of one question while a class of 60 is answering: each read is a
// Worker request, and every answer pushes new counts over the live channel.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const large = Size(1280, 900);

Future<FakeApi> _api({String type = 'single'}) => signedInApi({
  ...activityRoutes(
    activity: activityJson(status: 'open', type: type),
    stats: statsJson(type: type),
  ),
  'GET /activities/q1/learning': (o) async => json({'supported': false}),
});

Future<void> _open(WidgetTester tester, FakeApi api, {String type = 'single'}) async {
  await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
  await connectLive(tester, api, activities: [liveActivity(withKey: true, type: type, answered: 0)]);
}

/// 60 answers in 45 seconds, each with its counts. Returns the sequence number after them.
Future<int> _answering(WidgetTester tester, FakeApi api, {String type = 'single'}) async {
  for (var i = 1; i <= 60; i++) {
    api.live.last.push(
      'stats.update',
      seq: 1 + i,
      data: {
        'activity_id': 'q1',
        'run_no': 1,
        ...statsJson(o1: i, type: type),
      },
    );
    await tester.pump(const Duration(milliseconds: 750));
  }
  return 62;
}

int _responses(FakeApi api, String view) =>
    api.calls('GET', '/activities/q1/responses').where((r) => r.queryParameters['view'] == view).length;
int _learning(FakeApi api) => api.calls('GET', '/activities/q1/learning').length;

void main() {
  testWidgets('console: 60 answers are at most 6 reads of the list and of the panel, the end one more at once', (tester) async {
    final api = await _api();
    await _open(tester, api);
    final (list, panel) = (_responses(api, 'console'), _learning(api));
    final seq = await _answering(tester, api);
    expect(_responses(api, 'console') - list, inInclusiveRange(4, 6));
    expect(_learning(api) - panel, inInclusiveRange(4, 6));

    final before = _responses(api, 'console');
    api.live.last.push('activity.closed', seq: seq, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'});
    await pumpFrames(tester, 4);
    expect(_responses(api, 'console'), before + 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('console under the projector: no reads, one of each when it is seen again', (tester) async {
    final api = await _api();
    await _open(tester, api);
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 10));
    final (list, panel) = (_responses(api, 'console'), _learning(api));
    await _answering(tester, api);
    await tester.pump(const Duration(seconds: 15));
    expect((_responses(api, 'console'), _learning(api)), (list, panel));

    await tester.tap(find.byKey(const ValueKey('projector-close')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 15));
    expect((_responses(api, 'console'), _learning(api)), (list + 1, panel + 1));
    // More answers than the roster of 30 (guests): the count stands alone.
    expect(find.text('已作答 60 人'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector: 60 open answers are at most 16 reads of the wall, and the last answer is on it', (tester) async {
    var answers = 0;
    final api = await _api(type: 'text');
    api.routes['GET /activities/q1/responses'] = (o) async => json({
      'source': 'live',
      'phase': 'open',
      'anonymous': false,
      'results': [for (var i = 1; i <= answers; i++) responseJson('r$i', user: 's$i', text: 'text $i', name: null)],
      'next_cursor': null,
    });
    await _open(tester, api, type: 'text');
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    final before = _responses(api, 'projector');
    answers = 59;
    final seq = await _answering(tester, api, type: 'text');
    expect(_responses(api, 'projector') - before, inInclusiveRange(12, 16));

    answers = 60;
    api.live.last.push(
      'stats.update',
      seq: seq,
      data: {
        'activity_id': 'q1',
        'run_no': 1,
        ...statsJson(o1: 61, type: 'text'),
      },
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wall-r60')), findsOneWidget);

    // The names switch works at once, not after the gap.
    final reads = _responses(api, 'projector');
    api.live.last.push(
      'activity.updated',
      seq: seq + 1,
      data: {
        'activity_id': 'q1',
        'run_no': 1,
        'phase': 'open',
        'opened_at': 0,
        'ends_at': DateTime.now().millisecondsSinceEpoch + 60000,
        'allow_revise': false,
        'revealed': false,
        'show_names': true,
      },
    );
    await pumpFrames(tester, 2);
    expect(_responses(api, 'projector'), reads + 1);
    await tester.pumpWidget(const SizedBox());
  });
}
