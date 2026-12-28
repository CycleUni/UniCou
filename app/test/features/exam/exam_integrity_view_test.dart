import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/features/exam/exam_answer_view.dart';
import 'package:unicou_app/features/exam/exam_fullscreen.dart';
import 'package:unicou_app/features/exam/exam_monitor.dart';

import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show liveExam, mine, receipt, studentApi, tapKey;
import 'exam_fixtures.dart';
import 'exam_fullscreen_test.dart' show FakeExamBrowser;
import 'exam_monitor_test.dart' show monitoredExam;

const _asks = {
  'shuffle_items': false,
  'shuffle_options': false,
  'multi_scoring': 'all_or_nothing',
  'monitor': true,
  'monitor_fullscreen': true,
};

/// The paper with full screen, monitoring after the hand-in and copying, as the exam integrity spec asks.
void main() {
  late List<Map<String, Object?>> events;
  late List<Map<String, dynamic>> handedIn;
  late FakeExamBrowser browser;
  late FakeApi api;
  late ProviderContainer container;

  /// The code every report is refused with.
  String? refuse;

  /// The drafts sent, and how one is answered.
  late List<Map<String, dynamic>> drafts;
  late Map<String, Object?> Function(Map<String, dynamic> body) onDraft;

  /// What a hand-in is answered with instead of a receipt.
  (int, String)? turnedAway;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    events = [];
    handedIn = [];
    drafts = [];
    onDraft = (body) => {'seq': body['seq'], 'stored': true, 'beat': body.containsKey('beat')};
    browser = FakeExamBrowser();
    refuse = null;
    turnedAway = null;
  });

  Finder keyed(String k) => find.byKey(ValueKey(k));
  final cover = keyed('exam-fullscreen-cover');
  final question = find.text('說明理由');

  Future<void> open(
    WidgetTester tester, {
    Map<String, Object?> exam = _asks,
    bool revise = false,
    bool native = false,
    Duration left = const Duration(minutes: 10),
    Map<String, Object?>? submission,
    List<Override> extra = const [],
    bool accept = true,
    String location = '/courses/c1/exam/q1',
    bool settle = true,
  }) async {
    final endsAt = DateTime.now().add(left).millisecondsSinceEpoch;
    api = await studentApi(
      {
        'GET /activities/q1/my-response': (o) async => json(mine(const [], submission: submission)),
        'POST /activities/q1/monitor-events': (o) async {
          if (refuse case final code?) return FakeResponse.error(409, code);
          events.addAll((bodyOf(o)['events'] as List).cast<Map<String, Object?>>());
          return json({'stored': 1, 'suspicious_after_ms': 5000});
        },
        'PUT /activities/q1/draft': (o) async {
          drafts.add(bodyOf(o));
          return json(onDraft(drafts.last));
        },
        'POST /activities/q1/submission': (o) async {
          if (turnedAway case (final status, final code)) return FakeResponse.error(status, code);
          handedIn.add(bodyOf(o));
          return json({...receipt(), 'revise_allowed': revise});
        },
      },
      exam: examJson(
        student: true,
        items: [
          examItem('i2', type: 'text', prompt: '說明理由', withKey: false),
          examItem('i1', prompt: '1+1=?', withKey: false),
        ],
        allowRevise: revise,
        endsAt: endsAt,
        mySubmission: submission ?? submissionJson(),
        exam: exam,
      ),
    );
    container = await bootApp(
      tester,
      api,
      location: location,
      settle: false,
      size: const Size(600, 1600),
      extra: [if (!native) examBrowserProvider.overrideWithValue(browser), ...extra],
    );
    if (!settle) return;
    await connectLive(
      tester,
      api,
      activities: [liveExam(endsAt: endsAt, allowRevise: revise)],
    );
    await tester.pumpAndSettle();
    if (accept) await tapKey(tester, 'exam-monitor-accept');
  }

  /// Takes the paper away; what the reporter still has goes out.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  List<Map<String, Object?>> of(String kind) => [
    for (final e in events)
      if (e['kind'] == kind) e,
  ];

  testWidgets('leaving full screen covers the paper, its list and its bar; coming back brings all of it back', (tester) async {
    await open(tester);
    expect(browser.asked, 1, reason: 'the tap that accepts enters full screen');
    expect(cover, findsNothing);
    await tester.enterText(find.byType(TextField).first, 'because');
    browser.full.value = false;
    await tester.pumpAndSettle();
    expect(cover, findsOneWidget);
    expect(question, findsNothing);
    expect(keyed('exam-submit'), findsNothing);
    expect(keyed('exam-time'), findsOneWidget);
    await tapKey(tester, 'exam-fullscreen-enter');
    expect(cover, findsNothing);
    expect(question, findsOneWidget);
    expect(find.text('because'), findsOneWidget);
    expect(keyed('exam-submit'), findsOneWidget);
    await close(tester);
  });

  testWidgets('while answers change, the monitor’s beat goes along with the draft: one request a minute', (tester) async {
    await open(tester);
    expect((of('beat').length, drafts.length), (1, 0));
    for (var minute = 1; minute <= 3; minute++) {
      await tester.enterText(find.byType(TextField).first, 'because $minute');
      await tester.pump(examMonitorBeatEvery);
    }
    expect((of('beat').length, drafts.length), (1, 3));
    expect(drafts.map((d) => (d['beat'] as Map)['device_id']).toSet(), hasLength(1));
    // Nothing changed: the beat goes by itself.
    await tester.pump(examMonitorBeatEvery);
    expect((of('beat').length, drafts.length), (2, 3));
    // An older server says nothing of a beat.
    onDraft = (body) => {'seq': body['seq'], 'stored': true};
    await tester.enterText(find.byType(TextField).first, 'because');
    await tester.pump(examMonitorBeatEvery);
    expect((of('beat').length, drafts.length), (3, 4));
    await close(tester);
  });

  testWidgets('time runs out while covered: what was written is handed in', (tester) async {
    await open(tester, left: const Duration(seconds: 4));
    await tester.enterText(find.byType(TextField).first, 'because');
    browser.full.value = false;
    await tester.pump();
    expect(cover, findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 5)));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(handedIn, hasLength(1));
    expect('${handedIn.single}', contains('because'));
    expect(cover, findsNothing);
    await close(tester);
  });

  testWidgets('a browser without full screen: not covered, noted once', (tester) async {
    browser = FakeExamBrowser(supported: false);
    await open(tester);
    expect(cover, findsNothing);
    expect(question, findsOneWidget);
    await close(tester);
    expect([for (final e in of('no_fullscreen')) e['action']], ['unsupported']);
  });

  testWidgets('not covered: a native App, an exam that does not ask, an exam-only session', (tester) async {
    await open(tester, native: true);
    expect(cover, findsNothing);
    expect(question, findsOneWidget);
    await close(tester);

    SharedPreferences.setMockInitialValues({});
    await open(tester, exam: monitoredExam);
    expect((cover.evaluate().length, browser.asked), (0, 0));
    await close(tester);

    SharedPreferences.setMockInitialValues({});
    await open(tester, extra: [examOnlySessionProvider.overrideWithValue(true)]);
    expect((cover.evaluate().length, browser.asked), (0, 0));
    expect(question, findsOneWidget);
    await close(tester);
    expect(of('no_fullscreen'), isEmpty);
  });

  testWidgets('refused twice: the paper opens under a line that says so', (tester) async {
    browser.grants = false;
    await open(tester);
    expect(cover, findsOneWidget, reason: 'the tap that accepts is not one of the two');
    await tapKey(tester, 'exam-fullscreen-enter');
    expect(cover, findsOneWidget);
    await tapKey(tester, 'exam-fullscreen-enter');
    expect(cover, findsNothing);
    expect(keyed('exam-fullscreen-refused'), findsOneWidget);
    expect(question, findsOneWidget);
    await close(tester);
  });

  Future<void> handIn(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).first, 'because');
    await tester.pump();
    await tapKey(tester, 'exam-submit');
    await tapKey(tester, 'exam-hand-in');
    expect(handedIn, hasLength(1));
  }

  testWidgets('handed in: no full screen is asked for any more and monitoring ends, also when an older server allows revising', (
    tester,
  ) async {
    await open(tester, revise: true);
    await handIn(tester);
    browser.full.value = false;
    await tester.pumpAndSettle();
    expect(cover, findsNothing);
    expect(question, findsOneWidget);
    expect(keyed('submitted-receipt'), findsOneWidget);
    final before = of('beat').length;
    await tester.pump(examMonitorBeatEvery * 3);
    expect(of('beat').length, before);
    expect(of('no_fullscreen'), isEmpty);
    await close(tester);
  });

  final handedInJson = submissionJson(status: 'submitted', submittedAt: DateTime.now().millisecondsSinceEpoch - 1000);

  testWidgets('a handed-in paper shows its questions without full screen', (tester) async {
    await open(tester, submission: handedInJson, accept: false);
    expect(question, findsOneWidget);
    await close(tester);
  });

  /// The retries of a hand-in run out.
  Future<void> wait(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 3));
    }
  }

  testWidgets('a hand-in that waits here is said on the cover too, and goes out from there', (tester) async {
    turnedAway = (503, 'common.errUnavailable');
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'because');
    await tester.pump();
    await tapKey(tester, 'exam-submit');
    await tapKey(tester, 'exam-hand-in');
    await wait(tester);
    expect(keyed('outbox-waiting'), findsOneWidget);
    browser.full.value = false;
    await tester.pumpAndSettle();
    expect(cover, findsOneWidget);
    expect(question, findsNothing);
    expect(keyed('outbox-waiting').hitTestable(), findsOneWidget);
    turnedAway = null;
    await tapKey(tester, 'outbox-retry');
    await wait(tester);
    expect(handedIn, hasLength(1));
    expect(cover, findsNothing);
    expect(keyed('submitted-receipt'), findsOneWidget);
    await close(tester);
  });

  testWidgets('opened again outside full screen, the paper shows in no frame before the cover', (tester) async {
    SharedPreferences.setMockInitialValues({'uc.v1.g.exam_monitor_ack.q1': 's1:1'});
    var frames = 0;
    var seen = 0;
    tester.binding.addPersistentFrameCallback((_) {
      frames++;
      seen += question.evaluate().length;
    });
    await open(tester, accept: false);
    expect(cover, findsOneWidget);
    expect((frames > 3, seen), (true, 0));
    await tapKey(tester, 'exam-fullscreen-enter');
    expect(seen, greaterThan(0), reason: 'it would have been noticed');
    await close(tester);
  });

  testWidgets('closed for the server and then given more time: a new reporter begins at once', (tester) async {
    refuse = 'exam.errMonitorClosed';
    await open(tester);
    expect(events, isEmpty);
    refuse = null;
    final now = DateTime.now().millisecondsSinceEpoch;
    api.live.last.push(
      'snapshot',
      seq: 5,
      ts: now,
      data: {
        'server_now': now,
        'attendance': <Object>[],
        'activities': [liveExam(endsAt: now + 1800000)],
      },
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(of('open'), hasLength(1));
    await close(tester);
  });

  testWidgets('closed for the server while the paper stays open here: asked again a minute later', (tester) async {
    refuse = 'exam.errMonitorClosed';
    await open(tester);
    refuse = null;
    await tester.pump(examMonitorBeatEvery + const Duration(seconds: 1));
    await tester.pump();
    expect(of('open'), hasLength(1));
    await close(tester);
  });

  testWidgets('its reports end with the account', (tester) async {
    await open(tester);
    events.clear();
    container.read(examMonitorsProvider).keep(null);
    await tester.pump(examMonitorBeatEvery * 3);
    await close(tester);
    expect(events, isEmpty);
  });

  testWidgets('handed in for good: monitoring ends', (tester) async {
    await open(tester);
    await handIn(tester);
    await tester.pump();
    final before = of('beat').length;
    await tester.pump(examMonitorBeatEvery * 3);
    expect(of('beat').length, before);
    await close(tester);
  });

  testWidgets('a handed-in paper opened again on a device that never agreed is not monitored', (tester) async {
    await open(tester, revise: true, submission: handedInJson, accept: false);
    expect(question, findsOneWidget);
    expect(events, isEmpty);
    await close(tester);
  });

  testWidgets('a monitored paper cannot be selected on any route; the answer field stays as it is', (tester) async {
    // An activity's page has its text selectable; the exam's own page never had.
    await open(tester, exam: monitoredExam, location: '/courses/c1/activities/q1');
    expect(find.byType(ExamAnswerView), findsOneWidget);
    expect(SelectionContainer.maybeOf(tester.element(question)), isNull);
    expect(tester.widget<TextField>(find.byType(TextField).first).enableInteractiveSelection, isNot(false));
    await close(tester);
  });
}
