// The teacher's class page: what runs, the two start buttons, prepared questions, the described tools.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const phone = Size(390, 844);
const large = Size(1280, 900);

Finder k(String key) => find.byKey(ValueKey(key));

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(k(key));
  await tester.pumpAndSettle();
  await tester.tap(k(key));
  await tester.pumpAndSettle();
}

/// [ready] and [drafts] are what the two lists of questions answer.
Future<FakeApi> classApi({
  List<Map<String, dynamic>>? ready,
  List<Map<String, dynamic>> drafts = const [],
  Map<String, dynamic>? activity,
  bool archived = false,
  Routes extra = const {},
}) => signedInApi({
  ...activityRoutes(activity: activity ?? activityJson(status: 'open')),
  'GET /courses/c1/activities': (o) async => json({
    'results': o.queryParameters['status'] == 'draft' ? drafts : ready ?? [activityRow()],
    'next_cursor': null,
  }),
  if (archived) 'GET /courses/c1': (o) async => json({...courseDetail(), 'archived_at': 1760000000000}),
  ...extra,
});

const toolLines = [
  '口頭出題，學生用手機選 A–D 或打字回答',
  '學生用手機簽到，或由你逐一標記',
  '隨機抽出學生或組別',
  '學生匿名提問、互相按讚，可投影',
  '學生隨時回報理解、不理解、太快或太慢',
  '限時 30 秒，快速了解全班狀況',
  '用手機控制教室電腦的投影畫面',
];

void main() {
  double top(WidgetTester tester, String key) => tester.getTopLeft(k(key)).dy;

  testWidgets('every tool says what it does; start buttons first, then prepared questions, then tools', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    for (final t in toolLines) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(top(tester, 'quick-question'), lessThan(top(tester, 'ready-q1')));
    expect(top(tester, 'live-start-attendance'), lessThan(top(tester, 'ready-q1')));
    expect(top(tester, 'ready-q1'), lessThan(top(tester, 'draw-open')));
    expect(k('tool-slides'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('slides are listed where the server has them switched on', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, config: const AppConfig(slidesEnabled: true), settle: false);
    await connectLive(tester, api);
    expect(find.text('投影 PDF 講義，在任一頁直接出題'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('three prepared questions, then all of them and the drafts on request', (tester) async {
    final api = await classApi(
      ready: [for (var i = 1; i <= 5; i++) activityRow(id: 'q$i')],
      drafts: [activityRow(id: 'd1', status: 'draft')],
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    expect(k('ready-q3'), findsOneWidget);
    expect(k('ready-q4'), findsNothing);
    expect(k('draft-d1'), findsNothing);
    await tapKey(tester, 'ready-all');
    expect(k('ready-q5'), findsOneWidget);
    expect(k('draft-d1'), findsOneWidget);
    expect(k('save-play-d1'), findsOneWidget);
    // Folded again, the tools are back in reach.
    await tapKey(tester, 'ready-all');
    expect(k('ready-q4'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('three or fewer and no draft: nothing more to show', (tester) async {
    final api = await classApi(ready: [for (var i = 1; i <= 3; i++) activityRow(id: 'q$i')]);
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    expect(k('ready-q3'), findsOneWidget);
    expect(k('ready-all'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('only drafts: the way to them is still there', (tester) async {
    final api = await classApi(
      ready: const [],
      drafts: [activityRow(id: 'd1', status: 'draft')],
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'ready-all');
    expect(k('draft-d1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no question at all: one line and a way to add one', (tester) async {
    final api = await classApi(ready: const []);
    final c = await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    expect(k('no-ready'), findsOneWidget);
    expect(k('ready-all'), findsNothing);
    await tapKey(tester, 'no-ready-add');
    expect(currentPath(c), '/courses/c1/activities');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('archived: nothing can be started', (tester) async {
    final api = await classApi(
      archived: true,
      drafts: [activityRow(id: 'd1', status: 'draft')],
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    expect(k('ready-q1'), findsOneWidget);
    for (final key in [
      'quick-question',
      'live-start-attendance',
      'play-q1',
      'draw-open',
      'tool-qa',
      'tool-feedback',
      'pulse-start',
      'live-remote',
      'no-ready-add',
    ]) {
      expect(k(key), findsNothing, reason: key);
    }
    await tapKey(tester, 'ready-all');
    expect(k('draft-d1'), findsOneWidget);
    expect(k('save-play-d1'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('two quick presses ask once', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    await tester.tap(k('quick-question'));
    await tester.tap(k('quick-question'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(k('quick-single'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed quick question says so on the page', (tester) async {
    final api = await classApi(extra: {'POST /courses/c1/quick': (o) async => FakeResponse.error(409, 'courses.errArchived')});
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'quick-question');
    await tapKey(tester, 'quick-text');
    expect(k('class-start-error'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('switching a tool on brings what now runs into view', (tester) async {
    final api = await classApi(
      extra: {
        'PUT /courses/c1/live-qa': (o) async => json({'open': true, 'questions': <Object>[]}),
      },
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(390, 600), settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'tool-qa');
    expect(k('qa-view').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a tool that cannot be switched on says so and stays off', (tester) async {
    final api = await classApi(extra: {'PUT /courses/c1/live-qa': (o) async => FakeResponse.error(409, 'courses.errArchived')});
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    await tester.ensureVisible(k('tool-qa'));
    await tester.tap(k('tool-qa'));
    await pumpFrames(tester);
    expect(k('tool-qa'), findsOneWidget);
    expect(k('qa-strip'), findsNothing);
    expect(find.byType(UToast), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('text scale 1.3 at 320 px: no overflow, the last tool can be reached', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(320, 844), settle: false);
    await connectLive(tester, api);
    await tester.ensureVisible(k('live-remote'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(k('live-remote').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
