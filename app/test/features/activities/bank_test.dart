import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const large = Size(1280, 900);

Future<FakeApi> staffApi(Routes extra, {List<Map<String, dynamic>>? list}) => signedInApi({
  ...activityRoutes(
    list: list ?? [activityRow(), activityRow(id: 'q2', title: '心得', type: 'text', status: 'draft')],
  ),
  'GET /courses/c1/folders': (o) async => json({
    'results': [
      {'id': 'f1', 'name': '第一章', 'sort': 0},
    ],
  }),
  ...extra,
});

void main() {
  testWidgets('large: list and editor side by side; folder filter queries the API', (tester) async {
    final api = await staffApi({});
    final c = await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    expect(find.byKey(const ValueKey('activity-q1')), findsOneWidget);
    expect(find.text('問答題 · 草稿'), findsOneWidget);
    expect(find.text('選擇左側題目，或新增一題'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-prompt')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-play')), findsOneWidget);
    expect(currentPath(c), '/courses/c1/activities');

    await tester.tap(find.byKey(const ValueKey('folder-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一章').last);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/activities').last.queryParameters['folder'], 'f1');
  });

  testWidgets('compact: a row opens its own page', (tester) async {
    final api = await staffApi({});
    await bootApp(tester, api, location: '/courses/c1/activities');
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    // Pushed above the list (go_router keeps the shell location for pushes).
    expect(find.text('編輯題目'), findsOneWidget);
    expect(find.byKey(const ValueKey('act-play')), findsOneWidget);
  });

  testWidgets('play opens the activity and goes to its console', (tester) async {
    final api = await staffApi({
      'POST /activities/q1/open': (o) async => json({'activity_id': 'q1', 'run_no': 1, 'phase': 'open', 'ends_at': null}),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-play')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(api.calls('POST', '/activities/q1/open'), hasLength(1));
    expect(currentPath(c), '/courses/c1/live/q1');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('duplicate selects the copy; delete asks first and clears the selection', (tester) async {
    final api = await staffApi({
      'POST /activities/q1/duplicate': (o) async => json(activityJson(id: 'q3', title: '1+1=? 複本'), 201),
      'GET /activities/q3': (o) async => json(activityJson(id: 'q3', title: '1+1=? 複本')),
      'DELETE /activities/q3': (o) async => const FakeResponse(204),
    });
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-duplicate')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q3'), hasLength(1));
    expect(find.widgetWithText(TextField, '1+1=? 複本'), findsOneWidget);

    final listCalls = api.calls('GET', '/courses/c1/activities').length;
    await tester.tap(find.byKey(const ValueKey('act-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/activities/q3'), hasLength(1));
    expect(api.calls('GET', '/courses/c1/activities').length, listCalls + 1);
    expect(find.text('選擇左側題目，或新增一題'), findsOneWidget);
  });

  testWidgets('deleting a live question is refused by the server and explained', (tester) async {
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(activityJson(status: 'closed')),
      'DELETE /activities/q1': (o) async => FakeResponse.error(409, 'live.errStillOpen'),
    });
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.text('題目仍在進行中，請先停止'), findsOneWidget);
  });

  testWidgets('student: played questions only, a closed one opens its result page', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        list: [activityRow(status: 'closed')],
        activity: activityJson(status: 'closed', withKey: false),
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'd1', 'phase': 'closed', 'run_no': 1, 'results': <Object>[]}),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/activities', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('new-activity')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('activity-closed')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
