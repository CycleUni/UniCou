// The class page's layout with the real fonts: one scroll, narrow phones in both languages, a double press on a tool.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';
import '../../layout/layout_matrix.dart' show loadLayoutFonts;

Finder k(String key) => find.byKey(ValueKey(key));

const title = 'What does the T in STP stand for in marketing?';

Future<FakeApi> openPage(
  WidgetTester tester, {
  required Size size,
  Routes extra = const {},
  int ready = 3,
  List<Map<String, dynamic>> activities = const [],
  bool attendance = false,
  bool english = false,
}) async {
  final api = await signedInApi({
    ...activityRoutes(activity: activityJson(status: 'open')),
    'GET /courses/c1/activities': (o) async => json({
      'results': o.queryParameters['status'] == 'draft'
          ? [activityRow(id: 'd1', status: 'draft', title: title)]
          : [for (var i = 1; i <= ready; i++) activityRow(id: 'q$i', title: title)],
      'next_cursor': null,
    }),
    ...extra,
  });
  if (english) api.language = LanguagePref.en;
  await bootApp(tester, api, location: '/courses/c1/live', size: size, settle: false);
  await connectLive(
    tester,
    api,
    activities: activities,
    attendance: [
      if (attendance) liveSheet(code: true, counts: {'on_time': 30, 'late': 2, 'leave': 0, 'absent': 28, 'out_of_range': 0, 'roster': 60}),
    ],
  );
  return api;
}

void main() {
  setUpAll(loadLayoutFonts);

  void scaleText(WidgetTester tester, double scale) {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  /// Scroll views that go up and down in the content of the live tab.
  List<ScrollableState> scrolls(WidgetTester tester) => tester
      .stateList<ScrollableState>(find.descendant(of: k('live-console-body'), matching: find.byType(Scrollable)))
      .where((s) => s.position.axis == Axis.vertical)
      .toList();

  for (final (name, activities, last) in [
    ('class page', <Map<String, dynamic>>[], 'open-live-remote'),
    ('open question', [liveActivity(withKey: true)], 'responses'),
  ]) {
    testWidgets('wide window, $name: what is running scrolls away with the page, in one scroll view', (tester) async {
      await openPage(tester, size: const Size(1280, 600), activities: activities, attendance: true);
      expect(scrolls(tester), hasLength(1));
      expect(find.descendant(of: k('live-console-body'), matching: k('attendance-running')), findsOneWidget);
      final before = tester.getTopLeft(k('attendance-running')).dy;
      scrolls(tester).single.position.jumpTo(80);
      await tester.pump();
      // The course's title bar gets a little lower as well.
      expect(tester.getTopLeft(k('attendance-running')).dy, lessThanOrEqualTo(before - 80));
      expect(k(last), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final (tool, size) in [
    ('tool-feedback', const Size(360, 640)),
    ('tool-qa', const Size(360, 740)),
    ('tool-qa', const Size(390, 844)),
  ]) {
    testWidgets('$tool pressed twice at $size starts nothing else', (tester) async {
      final api = await openPage(tester, size: size);
      await showTool(tester, tool);
      final at = tester.getCenter(k(tool));
      final before = api.requests.length;
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 180));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(api.requests.skip(before).where((r) => r.method != 'GET'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final width in [320.0, 360.0, 390.0]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('English at $width px, text scale $scale: question titles stay readable, nothing overflows', (tester) async {
        scaleText(tester, scale);
        await openPage(tester, size: Size(width, 844), attendance: true, english: true);
        expect(find.text('Prepared questions'), findsOneWidget);
        await tester.ensureVisible(k('ready-all'));
        await tester.pumpAndSettle();
        await tester.tap(k('ready-all'));
        await tester.pumpAndSettle();
        for (final row in ['ready-q1', 'draft-d1']) {
          final text = find.descendant(of: k(row), matching: find.text(title));
          expect(tester.getSize(text).width, greaterThan(100), reason: row);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  for (final (width, scale) in [(390.0, 1.3), (320.0, 2.0)]) {
    testWidgets('English at $width px, text scale $scale: the running lines do not overflow', (tester) async {
      scaleText(tester, scale);
      final api = await openPage(tester, size: Size(width, 844), english: true);
      api.live.last.push('qa.state', seq: 1, data: {'open': true});
      api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
      await tester.pumpAndSettle();
      expect(k('feedback-strip'), findsOneWidget);
      await tester.tap(k('feedback-expand'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a question that cannot be loaded or shown still offers the other class tools', (tester) async {
    await openPage(
      tester,
      size: const Size(390, 844),
      activities: [liveActivity(withKey: true)],
      extra: {'GET /activities/q1': (o) async => FakeResponse.error(500, 'common.errInternal')},
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(k('live-other-tools'));
    await tester.pumpAndSettle();
    await tester.tap(k('live-other-tools'));
    await tester.pumpAndSettle();
    expect(k('live-start-attendance'), findsOneWidget);
    // Nothing else here draws.
    expect(k('draw-open'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('computer: once the stop button has scrolled away, one line at the bottom counts and stops', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(activity: activityJson(status: 'open')),
      'POST /activities/q1/close': (o) async => json({'phase': 'closing'}),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(1280, 500), settle: false);
    await connectLive(tester, api, activities: [liveActivity()], settle: false);
    await pumpFrames(tester);
    final bar = find.byKey(const ValueKey('live-stop-bar'));
    expect(bar, findsNothing);
    final page = find.ancestor(of: k('live-stop'), matching: find.byType(SingleChildScrollView)).first;
    await tester.drag(page, const Offset(0, -400));
    await pumpFrames(tester);
    expect(bar, findsOneWidget);
    expect(find.descendant(of: bar, matching: find.textContaining('已作答')), findsOneWidget);
    await tester.tap(k('live-stop-again'));
    await tester.pumpAndSettle();
    await tester.tap(k('confirm-ok'));
    await pumpFrames(tester);
    expect(api.calls('POST', '/activities/q1/close'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });
}
