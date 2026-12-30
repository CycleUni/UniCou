// The teacher's class page: what runs, the two start buttons, prepared questions, the described tools.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/countdown.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/attendance_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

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

const toolLines = ['學生匿名提問與按讚，可投影', '持續收集理解程度與教學速度', '單次調查，限時 30 秒', '以手機控制教室電腦的投影畫面'];

void main() {
  double top(WidgetTester tester, String key) => tester.getTopLeft(k(key)).dy;

  testWidgets('phone: what a class starts with, the prepared questions, then one line for the other tools', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    expect(tester.getSize(k('quick-question')).width, phone.width - 32);
    expect(top(tester, 'quick-question'), lessThan(top(tester, 'live-start-attendance')));
    expect(top(tester, 'draw-open'), top(tester, 'live-start-attendance'));
    expect(top(tester, 'draw-open'), lessThan(top(tester, 'ready-q1')));
    expect(top(tester, 'ready-q1'), lessThan(top(tester, 'class-tools-open')));
    expect(find.text('提問牆、課堂回饋、30 秒理解度調查、手機遙控投影'), findsOneWidget);
    // What they do is told where they are started.
    for (final t in toolLines) {
      expect(find.text(t), findsNothing, reason: t);
    }
    await showTool(tester, 'tool-qa');
    for (final t in toolLines) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(k('live-slides'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('computer: the names of the other tools beside the questions; a name tells what it does before it starts', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api);
    expect(tester.getTopLeft(k('open-tool-qa')).dx, greaterThan(tester.getTopRight(k('play-q1')).dx));
    // One row, the main action first and twice as wide.
    expect(top(tester, 'draw-open'), top(tester, 'quick-question'));
    expect(tester.getSize(k('quick-question')).width, closeTo(2 * tester.getSize(k('draw-open')).width, 1));
    expect(tester.getTopLeft(find.text('其他課堂工具')).dy, tester.getTopLeft(find.text('已備妥的題目')).dy);
    await showTool(tester, 'tool-feedback');
    expect(find.text('持續收集理解程度與教學速度'), findsOneWidget);
    expect(k('tool-qa'), findsNothing);
    expect(api.calls('PUT', '/courses/c1/live-feedback'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closed with questions left: its line stays, and the tools do not list it a second time', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    api.live.last.push('qa.state', seq: 2, data: {'open': true});
    api.live.last.push('qa.question', seq: 3, data: {'id': 'x1', 'text': '請問', 'votes': 0, 'created_at': 0});
    api.live.last.push('qa.state', seq: 4, data: {'open': false});
    await tester.pumpAndSettle();
    expect(find.text('已結束 · 1 則提問'), findsOneWidget);
    await showTool(tester, 'live-remote');
    expect(k('tool-qa'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone: what is on shares one line, and feedback opens over the page', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
    await tester.pumpAndSettle();
    // Alone it has the whole line.
    expect(tester.getSize(k('feedback-expand')).width, phone.width - 32);
    api.live.last.push('qa.state', seq: 3, data: {'open': true});
    await tester.pumpAndSettle();
    expect(top(tester, 'qa-view'), top(tester, 'feedback-expand'));
    expect(top(tester, 'qa-view'), lessThan(top(tester, 'quick-question')));
    // Projecting is one press on, for both.
    expect(k('feedback-projector'), findsNothing);
    final before = top(tester, 'quick-question');
    await tapKey(tester, 'feedback-expand');
    expect(k('feedback-sheet'), findsOneWidget);
    expect(k('feedback-projector'), findsOneWidget);
    expect(top(tester, 'quick-question'), before);
    // Switched off on another device: nothing is left to show.
    api.live.last.push('feedback.state', seq: 4, data: {'open': false, 'opened_at': null, 'round': 1});
    await tester.pumpAndSettle();
    expect(k('feedback-sheet'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone: projecting feedback leaves no sheet behind', (tester) async {
    final api = await classApi();
    final c = await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
    await tester.pumpAndSettle();
    await tapKey(tester, 'feedback-expand');
    await tapKey(tester, 'feedback-projector');
    expect(topPath(c), '/courses/c1/live/feedback');
    expect(k('feedback-sheet'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('computer: a tool that is on keeps its place in the column and says so; feedback unfolds there', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api);
    final (wall, feedback) = (top(tester, 'open-tool-qa'), top(tester, 'open-tool-feedback'));
    final quick = top(tester, 'quick-question');
    api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
    await tester.pumpAndSettle();
    expect(top(tester, 'open-tool-qa'), wall);
    expect(top(tester, 'feedback-expand'), feedback);
    expect(k('open-tool-feedback'), findsNothing);
    expect(find.text('開啟中 · 0 人已回饋'), findsOneWidget);
    // Nothing is added above the buttons.
    expect(top(tester, 'quick-question'), quick);
    await tapKey(tester, 'feedback-expand');
    expect(k('feedback-sheet'), findsNothing);
    expect(k('feedback-row-lost'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('computer, archived course: what is left on can still be read, nothing starts', (tester) async {
    final api = await classApi(
      extra: {
        'GET /courses/c1': (o) async => json({...courseDetail(), 'archived_at': 1760000000000}),
      },
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api);
    api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
    await tester.pumpAndSettle();
    await tapKey(tester, 'feedback-expand');
    expect(k('feedback-projector'), findsOneWidget);
    expect(k('feedback-off'), findsNothing);
    expect(k('open-tool-qa'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('slides are listed where the server has them switched on', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, config: const AppConfig(slidesEnabled: true), settle: false);
    await connectLive(tester, api);
    await showTool(tester, 'live-slides');
    expect(find.text('投影 PDF 講義，可於任一頁出題'), findsOneWidget);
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

  testWidgets('archived without questions: does not tell the teacher to add one', (tester) async {
    final api = await classApi(archived: true, ready: []);
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    expect(find.text('尚無已備妥的題目'), findsOneWidget);
    expect(find.textContaining('先新增'), findsNothing);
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
    for (final key in ['quick-question', 'live-start-attendance', 'play-q1', 'draw-open', 'class-tools-open', 'no-ready-add']) {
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

  testWidgets('quick question: named unless the teacher turns anonymous on', (tester) async {
    final sent = <Object?>[];
    final api = await classApi(
      extra: {
        'POST /courses/c1/quick': (o) async {
          sent.add(bodyOf(o)['anonymous']);
          return FakeResponse.error(500, 'common.errInternal');
        },
      },
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'quick-question');
    expect(find.text('教師與助教無法查看作答者；開放作答後無法改為記名'), findsOneWidget);
    await tapKey(tester, 'quick-anonymous');
    await tapKey(tester, 'quick-text');
    // Off again next time: anonymity cannot be taken back once the question is open.
    await tapKey(tester, 'quick-question');
    await tapKey(tester, 'quick-text');
    expect(sent, [true, null]);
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
    await showTool(tester, 'tool-qa');
    await tester.tap(k('tool-qa'));
    await tester.pumpAndSettle();
    // The page takes no presses for half a second after a tool was switched on.
    await tester.pump(const Duration(milliseconds: 500));
    expect(k('qa-view').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a tool that cannot be switched on says so and stays off', (tester) async {
    final api = await classApi(extra: {'PUT /courses/c1/live-qa': (o) async => FakeResponse.error(409, 'courses.errArchived')});
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    await showTool(tester, 'tool-qa');
    await tester.tap(k('tool-qa'));
    await pumpFrames(tester);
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
    await showTool(tester, 'live-remote');
    expect(tester.takeException(), isNull);
    expect(k('live-remote').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  Future<FakeApi> withSheet(WidgetTester tester, {bool code = true}) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(
      tester,
      api,
      attendance: [
        liveSheet(code: code, counts: {'on_time': 30, 'late': 2, 'leave': 0, 'absent': 28, 'out_of_range': 0, 'roster': 60}),
      ],
    );
    return api;
  }

  testWidgets('attendance card: time left, count, code on the projector', (tester) async {
    await withSheet(tester);
    final card = k('attendance-running');
    expect(find.descendant(of: card, matching: find.text('32／60')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.byType(Countdown)), findsOneWidget);
    expect(k('go-attendance'), findsOneWidget);
    await tester.tap(k('running-show-code'));
    await pumpFrames(tester);
    expect(topPath(ProviderScope.containerOf(tester.element(find.byType(Navigator).first))), '/courses/c1/attendance/a1/code');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no code on the sheet: no code button', (tester) async {
    await withSheet(tester, code: false);
    expect(k('attendance-running'), findsOneWidget);
    expect(k('running-show-code'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('everything running on a phone: attendance, question, Q&A, feedback, in that order', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api, attendance: [liveSheet()], activities: [liveActivity(withKey: true)]);
    api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
    api.live.last.push('qa.state', seq: 3, data: {'open': true});
    await tester.pumpAndSettle();
    expect(top(tester, 'attendance-running'), lessThan(top(tester, 'vote-bars')));
    expect(top(tester, 'vote-bars'), lessThan(top(tester, 'qa-strip')));
    expect(top(tester, 'qa-strip'), top(tester, 'feedback-strip'));
    // The shares show when they are asked for.
    expect(k('feedback-row-lost'), findsNothing);
    await tapKey(tester, 'feedback-expand');
    expect(k('feedback-row-lost'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('two open questions: the chips stay after picking one', (tester) async {
    final api = await classApi(
      extra: {
        'GET /activities/q2': (o) async => json({...activityJson(status: 'open'), 'id': 'q2'}),
      },
    );
    final c = await bootApp(tester, api, location: '/courses/c1/live/q1', size: phone, settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(withKey: true),
        liveActivity(id: 'q2', withKey: true),
      ],
    );
    expect(tester.widget<UChip>(k('pick-q1')).selected, isTrue);
    await tester.tap(k('pick-q2'));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/c1/live/q2');
    expect(tester.widget<UChip>(k('pick-q2')).selected, isTrue);
    expect(k('pick-q1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> stop(WidgetTester tester) async {
    await tester.tap(k('live-stop'));
    await tester.pumpAndSettle();
    await tester.tap(k('confirm-ok'));
    await pumpFrames(tester);
  }

  final closing = json({'status': 'closing', 'closed_at': 0});

  testWidgets('stop: back on the class page, with the way to its results and the other tools', (tester) async {
    final api = await classApi(extra: {'POST /activities/q1/close': (o) async => closing});
    final c = await bootApp(tester, api, location: '/courses/c1/live/q1', size: phone, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await stop(tester);
    expect(currentPath(c), '/courses/c1/live');
    expect(k('just-stopped-q1'), findsOneWidget);
    expect(find.text('結算中…'), findsWidgets);
    expect(k('quick-question'), findsOneWidget);
    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'});
    api.live.last.push('activity.settled', seq: 3, data: {'activity_id': 'q1', 'run_no': 1, 'response_count': 0});
    await tester.pumpAndSettle();
    expect(find.text('結算中…'), findsNothing);
    expect(k('class-page'), findsOneWidget);
    await tapKey(tester, 'stopped-results');
    expect(currentPath(c), '/courses/c1/live/q1');
    expect(k('vote-bars'), findsOneWidget);
    // Its own page needs no row about it; back on the class page it is still offered.
    expect(k('just-stopped-q1'), findsNothing);
    c.read(routerProvider).go('/courses/c1/live');
    await tester.pumpAndSettle();
    expect(k('just-stopped-q1'), findsOneWidget);
    // Whatever opens next takes its place.
    api.live.last.push('activity.opened', seq: 4, data: liveActivity(id: 'q2', withKey: true));
    await pumpFrames(tester);
    expect(k('just-stopped-q1'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stop fails: the row says so and retries', (tester) async {
    var fail = true;
    final api = await classApi(
      extra: {
        'POST /activities/q1/close': (o) async => fail ? FakeResponse.error(500, 'common.errInternal') : closing,
        // The server still has it open when asked again.
        'GET /courses/c1/live': (o) async => json({
          'server_now': 0,
          'attendance': <Object>[],
          'activities': [liveActivity(withKey: true)],
        }),
      },
    );
    await bootApp(tester, api, location: '/courses/c1/live/q1', size: phone, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await stop(tester);
    expect(find.descendant(of: k('just-stopped-q1'), matching: find.textContaining('結算失敗')), findsOneWidget);
    fail = false;
    await tester.tap(k('stopped-retry'));
    await pumpFrames(tester);
    expect(api.calls('POST', '/activities/q1/close'), hasLength(2));
    expect(k('stopped-retry'), findsNothing);
    expect(k('class-page'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('another teacher stops it: the console stays on the question', (tester) async {
    final api = await classApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'});
    await pumpFrames(tester);
    expect(k('live-bottom-bar'), findsOneWidget);
    expect(k('just-stopped-q1'), findsNothing);
    expect(k('class-page'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stopping one of two open questions goes on with the other', (tester) async {
    final api = await classApi(
      extra: {
        'POST /activities/q1/close': (o) async => closing,
        'GET /activities/q2': (o) async => json({...activityJson(status: 'open'), 'id': 'q2', 'title': '另一題'}),
      },
    );
    await bootApp(tester, api, location: '/courses/c1/live/q1', size: phone, settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(withKey: true),
        liveActivity(id: 'q2', withKey: true),
      ],
    );
    await stop(tester);
    expect(k('console-q2'), findsOneWidget);
    expect(k('just-stopped-q1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an exam whose extensions still run: its console comes back', (tester) async {
    final api = await classApi(
      extra: {
        'POST /activities/q1/close': (o) async => json({'status': 'open', 'closed_at': null}),
      },
    );
    final c = await bootApp(tester, api, location: '/courses/c1/live/q1', size: phone, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await stop(tester);
    expect(currentPath(c), '/courses/c1/live');
    expect(k('console-q1'), findsOneWidget);
    expect(k('just-stopped-q1'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  group('a question is open: the other class tools', () {
    Future<(FakeApi, ProviderContainer)> open(WidgetTester tester, {Size size = phone, Routes extra = const {}}) async {
      final api = await classApi(
        ready: [activityRow(id: 'q2')],
        extra: extra,
      );
      final c = await bootApp(tester, api, location: '/courses/c1/live', size: size, settle: false);
      await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
      if (size == phone) await tapKey(tester, 'live-more');
      await tapKey(tester, 'live-other-tools');
      expect(k('class-tools-sheet'), findsOneWidget);
      return (api, c);
    }

    testWidgets('phone: more → other class tools → a prepared question opens', (tester) async {
      final (_, c) = await open(
        tester,
        extra: {
          'GET /activities/q2': (o) async => json({...activityJson(status: 'open'), 'id': 'q2'}),
          'POST /activities/q2/open': (o) async => json({'activity_id': 'q2', 'run_no': 1, 'phase': 'open', 'ends_at': null}),
        },
      );
      expect(k('quick-question'), findsOneWidget);
      // The console's own draw button already knows this question.
      expect(k('draw-open'), findsNothing);
      await tapKey(tester, 'play-q2');
      expect(k('class-tools-sheet'), findsNothing);
      expect(currentPath(c), '/courses/c1/live/q2');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('computer: one press away; a quick question from there opens', (tester) async {
      final (api, c) = await open(
        tester,
        size: large,
        extra: {
          'POST /courses/c1/quick': (o) async => json({...activityJson(status: 'open'), 'id': 'q2'}, 201),
          'GET /activities/q2': (o) async => json({...activityJson(status: 'open'), 'id': 'q2'}),
        },
      );
      await tapKey(tester, 'quick-question');
      await tapKey(tester, 'quick-text');
      expect(api.calls('POST', '/courses/c1/quick'), hasLength(1));
      expect(k('class-tools-sheet'), findsNothing);
      expect(currentPath(c), '/courses/c1/live/q2');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('attendance started from the sheet: the sheet closes, the card shows', (tester) async {
      final (api, _) = await open(tester, extra: {'POST /courses/c1/attendance': (o) async => json(sheetJson(status: 'open'), 201)});
      await tapKey(tester, 'live-start-attendance');
      await tapKey(tester, 'create-attendance');
      expect(k('class-tools-sheet'), findsNothing);
      api.live.last.push('attendance.opened', seq: 2, data: liveSheet());
      await tester.pumpAndSettle();
      expect(k('attendance-running'), findsOneWidget);
      expect(k('live-stop'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a tool switched on from the sheet: the sheet closes and its strip is there', (tester) async {
      await open(
        tester,
        extra: {
          'PUT /courses/c1/live-qa': (o) async => json({'open': true, 'questions': <Object>[]}),
        },
      );
      await tapKey(tester, 'tool-qa');
      expect(k('class-tools-sheet'), findsNothing);
      expect(k('qa-strip'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a tool page from the sheet', (tester) async {
      final (_, c) = await open(tester);
      await tapKey(tester, 'live-remote');
      expect(k('class-tools-sheet'), findsNothing);
      expect(topPath(c), '/courses/c1/live/remote');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the question ends while the sheet is open: no error', (tester) async {
      final (api, _) = await open(tester);
      api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'});
      api.live.last.push('activity.settled', seq: 3, data: {'activity_id': 'q1', 'run_no': 1, 'response_count': 0});
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(k('quick-question'), findsOneWidget);
      // Let the console's last reads finish.
      await pumpFrames(tester);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the course is archived while the sheet is open: it closes', (tester) async {
      var archived = false;
      final (api, _) = await open(
        tester,
        extra: {
          'GET /courses/c1': (o) async => json({...courseDetail(), 'archived_at': archived ? 1760000000000 : null}),
        },
      );
      archived = true;
      api.live.last.push('course.archived', seq: 2, data: {'course_id': 'c1'});
      await tester.pump();
      api.live.last.serverClose(4010);
      await tester.pumpAndSettle();
      expect(k('class-tools-sheet'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
