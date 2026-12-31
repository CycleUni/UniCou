import 'dart:ui' show KeyData, KeyEventDeviceType, KeyEventType, ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton, kSecondaryButton;
import 'package:flutter/services.dart' show HardwareKeyboard, LogicalKeyboardKey, PhysicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/features/activities/activity_models.dart' show ExamSettings;
import 'package:unicou_app/features/exam/exam_answer_view.dart';
import 'package:unicou_app/features/exam/exam_focus.dart';
import 'package:unicou_app/features/exam/exam_fullscreen.dart';
import 'package:unicou_app/features/exam/exam_monitor.dart';
import 'package:unicou_app/shared/math/math_text.dart' show MathText;
import 'package:unicou_app/shared/ui/ui.dart' show UButton;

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

/// Covered without the focus, not asked for full screen.
const _covers = {...monitoredExam, 'cover_on_blur': true};

/// The paper with full screen, monitoring after the hand-in and copying, as the exam integrity spec asks.
void main() {
  late List<Map<String, Object?>> events;
  late List<Map<String, dynamic>> handedIn;
  late FakeExamBrowser browser;
  late FakeApi api;
  late ProviderContainer container;

  /// The paper as the server has it now.
  late Map<String, dynamic> paper;

  /// The paper's own, and whether its window has the focus.
  late ExamFocusControl focus;
  late bool focused;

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
    focused = true;
  });

  Finder keyed(String k) => find.byKey(ValueKey(k));
  final cover = keyed('exam-fullscreen-cover');
  final focusCover = keyed('exam-focus-cover');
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
    bool number = false,
  }) async {
    final endsAt = DateTime.now().add(left).millisecondsSinceEpoch;
    api = await studentApi(
      {
        'GET /activities/q1': (o) async => json(paper),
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
      exam: paper = examJson(
        student: true,
        items: [
          examItem('i2', type: number ? 'numeric' : 'text', prompt: '說明理由', withKey: false),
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

  group('printing gives a blank page', () {
    /// What was asked to print in place of the paper, and how many of those are over.
    late List<String> blanked;
    late int ended;
    setUp(() {
      blanked = [];
      ended = 0;
    });
    List<Override> printer() => [
      examPrintProvider.overrideWithValue((text) {
        blanked.add(text);
        return () => ended++;
      }),
    ];

    /// The blank prints in force: the page can be built anew, ending one and beginning the next.
    int inForce() => blanked.length - ended;

    testWidgets('from the questions on, over the hand-in, until the page goes', (tester) async {
      await open(tester, accept: false, extra: printer());
      expect(blanked, isEmpty, reason: 'the notice shows no question');
      await tapKey(tester, 'exam-monitor-accept');
      expect(blanked, ['考試頁面無法列印']);
      expect(inForce(), 1);
      await handIn(tester);
      await tester.pumpAndSettle();
      expect(inForce(), 1);
      await close(tester);
      expect(inForce(), 0);
    });

    testWidgets('a handed-in paper on a device that never agreed', (tester) async {
      await open(tester, submission: handedInJson, accept: false, extra: printer());
      expect(inForce(), 1);
      await close(tester);
      expect(inForce(), 0);
    });

    testWidgets('not without the monitor', (tester) async {
      await open(tester, exam: {..._asks, 'monitor': false}, accept: false, extra: printer());
      expect(question, findsOneWidget);
      await close(tester);
      expect(blanked, isEmpty);
    });

    testWidgets('ended when the exam closes', (tester) async {
      await open(tester, extra: printer());
      expect(inForce(), 1);
      final now = DateTime.now().millisecondsSinceEpoch;
      api.live.last.push(
        'snapshot',
        seq: 5,
        ts: now,
        data: {
          'server_now': now,
          'attendance': <Object>[],
          'activities': [
            {...liveExam(), 'phase': 'closed'},
          ],
        },
      );
      await tester.pumpAndSettle();
      expect(inForce(), 0);
      await close(tester);
      expect(inForce(), 0);
    });

    final mark = keyed('paper-watermark');
    const marked = {..._asks, 'watermark': true};

    Future<void> myTimeIsUp(WidgetTester tester) async {
      api.live.last.push(
        'activity.updated',
        seq: 5,
        data: {'activity_id': 'q1', 'run_no': 1, 'phase': 'closed', 'ended_reason': 'time_up'},
      );
      await tester.pump();
      await tester.pumpAndSettle();
    }

    testWidgets('my own time over while others write: still blank and marked, until the results show', (tester) async {
      await open(tester, exam: marked, extra: printer());
      expect((inForce(), mark.evaluate().length), (1, 1));
      await myTimeIsUp(tester);
      expect(keyed('exam-time-up-card'), findsOneWidget);
      expect(question, findsOneWidget);
      expect((inForce(), mark.evaluate().length), (1, 1));
      api.live.last.push('activity.updated', seq: 6, data: {'activity_id': 'q1', 'run_no': 1, 'phase': 'closed', 'revealed': true});
      await tester.pumpAndSettle();
      expect((inForce(), mark.evaluate().length), (0, 0));
      await close(tester);
    });

    testWidgets('a make-up still to come: neither, on the page with its date', (tester) async {
      await open(tester, exam: marked, extra: printer());
      expect((inForce(), mark.evaluate().length), (1, 1));
      final starts = DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch;
      api.live.last.push(
        'activity.updated',
        seq: 5,
        data: {
          'activity_id': 'q1',
          'run_no': 1,
          'phase': 'closed',
          'ended_reason': 'time_up',
          'my_window': {'state': 'pending', 'makeup_starts_at': starts},
        },
      );
      paper = {
        ...paper,
        'status': 'closed',
        'time_up_for_me': true,
        'items': <Object>[],
        'my_window': {'state': 'pending', 'starts_at': starts},
      };
      api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_limits', 'id': 'q1'});
      await tester.pumpAndSettle();
      expect(keyed('exam-makeup-pending'), findsOneWidget);
      expect(question, findsNothing);
      expect((inForce(), mark.evaluate().length), (0, 0));
      await close(tester);
    });

    testWidgets('closed for everybody: neither', (tester) async {
      await open(tester, exam: marked, extra: printer());
      expect((inForce(), mark.evaluate().length), (1, 1));
      api.live.last.push('activity.updated', seq: 5, data: {'activity_id': 'q1', 'run_no': 1, 'phase': 'closed'});
      final now = DateTime.now().millisecondsSinceEpoch;
      api.live.last.push(
        'snapshot',
        seq: 6,
        ts: now,
        data: {
          'server_now': now,
          'attendance': <Object>[],
          'activities': [
            {...liveExam(), 'phase': 'closed'},
          ],
        },
      );
      await tester.pumpAndSettle();
      expect((inForce(), mark.evaluate().length), (0, 0));
      await close(tester);
    });

    testWidgets('ended when the monitor is turned off', (tester) async {
      await open(tester, extra: printer());
      expect(inForce(), 1);
      paper = {
        ...paper,
        'exam': {..._asks, 'monitor': false},
      };
      api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_limits', 'id': 'q1'});
      await tester.pumpAndSettle();
      expect(inForce(), 0);
      await close(tester);
    });

    testWidgets('ended with the account', (tester) async {
      await open(tester, extra: printer());
      expect(inForce(), 1);
      container.read(authStateProvider.notifier).set(const SignedIn(userId: 's2', role: GlobalRole.student, displayName: '另一人'));
      await tester.pumpAndSettle();
      expect(inForce(), 0);
      await close(tester);
      expect(inForce(), 0);
    });
  });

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

  /// Whether an answer went out in a draft.
  bool answered() => drafts.any((d) => (d['answers'] as List).isNotEmpty);

  /// Opens the paper in a window of a browser that tells of its focus here alone.
  Future<void> openWindow(
    WidgetTester tester, {
    Map<String, Object?> exam = _covers,
    bool windowed = true,
    Duration left = const Duration(minutes: 10),
    Map<String, Object?>? submission,
    bool accept = true,
    List<Override> extra = const [],
  }) => open(
    tester,
    exam: exam,
    left: left,
    submission: submission,
    accept: accept,
    extra: [
      examFocusProvider.overrideWithValue(
        () => focus = ExamFocusControl(windowed: windowed, focused: () => focused, browser: true, listen: false),
      ),
      ...extra,
    ],
  );

  /// Another window is used, long enough to cover the paper.
  Future<void> leaveWindow(WidgetTester tester) async {
    focused = false;
    focus.onLifecycle(AppLifecycleState.inactive);
    await tester.pump(examBlurDelay);
    await tester.pumpAndSettle();
  }

  void comeBack() {
    focused = true;
    focus.onFocus();
  }

  test('cover_on_blur and watermark: missing reads as off; what is stored is sent, also with the monitor off', () {
    const none = ExamSettings();
    expect((none.coverOnBlur, none.watermark), (false, false));
    final old = ExamSettings.fromJson(monitoredExam);
    expect((old.coverOnBlur, old.watermark), (false, false));
    final both = ExamSettings.fromJson(const {'cover_on_blur': true, 'watermark': true}).copyWith(shuffleItems: true);
    expect((both.monitor, both.coverOnBlur, both.watermark), (false, true, true));
    expect(both.toJson(), allOf(containsPair('cover_on_blur', true), containsPair('watermark', true)));
    final off = both.copyWith(coverOnBlur: false, watermark: false);
    expect(off.toJson(), allOf(containsPair('cover_on_blur', false), containsPair('watermark', false)));
  });

  testWidgets('without the focus the paper is covered, its list and its bar too', (tester) async {
    final semantics = tester.ensureSemantics();
    await openWindow(tester);
    expect(focusCover, findsNothing);
    expect(find.semantics.byLabel(RegExp('說明理由')), findsAtLeast(1));
    await tester.enterText(find.byType(TextField).first, 'because');
    await leaveWindow(tester);
    expect(focusCover, findsOneWidget);
    expect(find.text('回到這個視窗以繼續作答'), findsOneWidget);
    expect((cover.evaluate().length, keyed('exam-fullscreen-enter').evaluate().length), (0, 0));
    expect(question, findsNothing);
    expect(keyed('exam-submit'), findsNothing);
    expect(keyed('exam-time'), findsOneWidget);
    expect(find.semantics.byLabel(RegExp('說明理由')), findsNothing);
    expect(find.semantics.byValue('because'), findsNothing);
    final field = tester.widget<EditableText>(find.byType(EditableText, skipOffstage: false).first).focusNode;
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(field.hasFocus, isFalse);
    }
    comeBack();
    await tester.pump(examBlurSettle);
    await tester.pumpAndSettle();
    expect(focusCover, findsNothing);
    expect(question, findsOneWidget);
    expect(find.text('because'), findsOneWidget);
    expect(keyed('exam-submit'), findsOneWidget);
    semantics.dispose();
    await close(tester);
  });

  testWidgets('the click that comes back answers nothing', (tester) async {
    await openWindow(tester);
    final option = tester.getCenter(keyed('item1-exam-option-0'));

    // The browser tells of the focus while the button is down.
    await leaveWindow(tester);
    final press = await tester.startGesture(option);
    await tester.pump(const Duration(milliseconds: 20));
    comeBack();
    await tester.pump(const Duration(seconds: 1));
    expect(focusCover, findsOneWidget, reason: 'the button is still down');
    await press.up();
    await tester.pumpAndSettle();
    expect((focusCover.evaluate().length, question.evaluate().length), (0, 1));

    // Just before.
    await leaveWindow(tester);
    comeBack();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tapAt(option);
    await tester.pump(examBlurSettle);
    await tester.pumpAndSettle();
    expect((focusCover.evaluate().length, question.evaluate().length), (0, 1));

    await tester.pump(const Duration(minutes: 2));
    expect(answered(), isFalse);
    // The same place answers once the paper is back.
    await tester.tapAt(option);
    await tester.pump(const Duration(minutes: 2));
    expect(answered(), isTrue);
    await close(tester);
  });

  testWidgets('a press that the browser takes away, or that lasts too long, answers nothing either', (tester) async {
    await openWindow(tester);
    final option = tester.getCenter(keyed('item1-exam-option-0'));
    for (final cancel in [true, false]) {
      await leaveWindow(tester);
      final press = await tester.startGesture(option);
      comeBack();
      await tester.pump(const Duration(seconds: 1));
      expect(focusCover, findsOneWidget);
      if (cancel) {
        await press.cancel();
        await tester.pumpAndSettle();
        expect((focusCover.evaluate().length, question.evaluate().length), (0, 1));
      } else {
        await tester.pump(examBlurHold);
        await tester.pumpAndSettle();
        expect((focusCover.evaluate().length, question.evaluate().length), (0, 1));
        await press.moveBy(const Offset(1, 1));
        await press.up();
        await tester.pumpAndSettle();
      }
    }
    await tester.pump(const Duration(minutes: 2));
    expect(answered(), isFalse);
    await close(tester);
  });

  testWidgets('a key uncovers a page that has the focus, and does nothing else', (tester) async {
    await openWindow(tester);
    final option = Focus.of(tester.element(find.descendant(of: keyed('item1-exam-option-0'), matching: find.byType(MathText))));
    option.requestFocus();
    await tester.pump();
    expect(option.hasPrimaryFocus, isTrue);
    await leaveWindow(tester);
    // The focus is elsewhere: that key was not for this window.
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(focusCover, findsOneWidget);

    // It is back, but nobody told.
    focused = true;
    expect(await tester.sendKeyDownEvent(LogicalKeyboardKey.enter), isTrue);
    expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter), isTrue);
    await tester.pump(examBlurSettle);
    await tester.pumpAndSettle();
    expect((focusCover.evaluate().length, option.hasPrimaryFocus), (0, true));
    // Still the same press.
    expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter), isTrue);
    expect(await tester.sendKeyUpEvent(LogicalKeyboardKey.enter), isTrue);
    await tester.pump(const Duration(minutes: 2));
    expect(answered(), isFalse);
    // The next one answers.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(minutes: 2));
    expect(answered(), isTrue);
    await close(tester);
  });

  testWidgets('desktop App: a press uncovers only once the window is active, and answers nothing', (tester) async {
    // The App's own control: outside a browser the page always says that it has the focus.
    await open(tester, exam: _covers);
    final option = tester.getCenter(keyed('item1-exam-option-0'));
    void window(AppLifecycleState s) => tester.binding.handleAppLifecycleStateChanged(s);

    Future<void> leave() async {
      window(AppLifecycleState.inactive);
      await tester.pump(examBlurDelay);
      await tester.pumpAndSettle();
      expect(focusCover, findsOneWidget);
    }

    Future<void> back() async {
      await tester.pump(examBlurSettle);
      await tester.pumpAndSettle();
      expect((focusCover.evaluate().length, question.evaluate().length), (0, 1));
    }

    // Cmd+click on a window behind another one: macOS passes the press on and leaves the App inactive.
    await leave();
    for (final button in [kPrimaryButton, kSecondaryButton]) {
      await tester.tapAt(option, buttons: button, kind: PointerDeviceKind.mouse);
      for (final wait in [examBlurSettle, examBlurHold]) {
        await tester.pump(wait);
        await tester.pumpAndSettle();
        expect(focusCover, findsOneWidget);
      }
    }

    // The press that makes it active: told while it is down.
    final press = await tester.startGesture(option, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 20));
    window(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(focusCover, findsOneWidget, reason: 'the button is still down');
    await press.up();
    await back();

    // Just before.
    await leave();
    window(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tapAt(option, kind: PointerDeviceKind.mouse);
    await back();

    await tester.pump(const Duration(minutes: 2));
    expect(answered(), isFalse);
    await tester.tapAt(option, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(minutes: 2));
    expect(answered(), isTrue);
    await close(tester);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.macOS}));

  testWidgets('a key the engine makes up is no press: the mouse moved over the window with Shift down in another one', (tester) async {
    /// As the engine tells of a modifier it finds in a mouse message.
    void madeUp(KeyEventType type, [PhysicalKeyboardKey key = PhysicalKeyboardKey.shiftLeft, LogicalKeyboardKey? logical]) =>
        tester.binding.platformDispatcher.onKeyData!(
          KeyData(
            timeStamp: Duration.zero,
            type: type,
            physical: key.usbHidUsage,
            logical: (logical ?? LogicalKeyboardKey.shiftLeft).keyId,
            character: null,
            synthesized: true,
            deviceType: KeyEventDeviceType.keyboard,
          ),
        );

    Future<void> leave() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(examBlurDelay);
      await tester.pumpAndSettle();
      expect(focusCover, findsOneWidget);
    }

    // The App's own control: outside a browser the page always says that it has the focus.
    await open(tester, exam: _covers);
    await leave();
    madeUp(KeyEventType.down);
    expect(HardwareKeyboard.instance.isShiftPressed, isTrue);
    for (final wait in [examBlurSettle, examBlurHold]) {
      await tester.pump(wait);
      await tester.pumpAndSettle();
      expect(focusCover, findsOneWidget);
    }
    madeUp(KeyEventType.up);
    await tester.pump(examBlurHold);
    expect((focusCover.evaluate().length, HardwareKeyboard.instance.isShiftPressed), (1, false));

    // A real one is.
    expect(await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft), isTrue);
    await tester.pump(examBlurSettle);
    await tester.pumpAndSettle();
    expect(focusCover, findsNothing);
    expect(await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    // One whose end the engine makes up is over with it: the next press is the paper's.
    await leave();
    expect(await tester.sendKeyDownEvent(LogicalKeyboardKey.enter), isTrue);
    madeUp(KeyEventType.up, PhysicalKeyboardKey.enter, LogicalKeyboardKey.enter);
    await tester.pump(examBlurSettle);
    await tester.pumpAndSettle();
    expect(focusCover, findsNothing);
    final option = Focus.of(tester.element(find.descendant(of: keyed('item1-exam-option-0'), matching: find.byType(MathText))));
    option.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(minutes: 2));
    expect(answered(), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await close(tester);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.macOS}));

  testWidgets('the full-screen button takes keys; the one held there does not go on into the paper', (tester) async {
    await openWindow(tester, exam: const {..._asks, 'cover_on_blur': true});
    final field = tester.widget<EditableText>(find.byType(EditableText).first).focusNode;
    field.requestFocus();
    await tester.pump();
    browser.full.value = false;
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect((cover.evaluate().length, field.hasFocus), (0, true));
    expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter), isTrue);
    expect(await tester.sendKeyUpEvent(LogicalKeyboardKey.enter), isTrue);
    await close(tester);
  });

  group('the caret in a one-line answer', () {
    final answer = find.byType(EditableText, skipOffstage: false).first;
    TextEditingValue value(WidgetTester tester) => tester.widget<EditableText>(answer).controller.value;

    /// The browser tells that the view has the focus, or has it no more.
    void view(WidgetTester tester, ViewFocusState state) => tester.binding.handleViewFocusChanged(
      ViewFocusEvent(viewId: tester.view.viewId, state: state, direction: ViewFocusDirection.undefined),
    );

    /// `12` with the caret in the middle.
    Future<void> write(WidgetTester tester, {required Map<String, Object?> exam}) async {
      await open(tester, exam: exam, number: true);
      FocusManager.instance.listenToApplicationLifecycleChangesIfSupported();
      await tester.enterText(find.byType(TextField).first, '12');
      tester.widget<EditableText>(answer).controller.selection = const TextSelection.collapsed(offset: 1);
      await tester.pump();
    }

    /// A key typed in the field adds to what is there.
    Future<void> goesOn(WidgetTester tester) async {
      expect(tester.widget<EditableText>(answer).focusNode.hasFocus, isTrue);
      expect(value(tester).selection, const TextSelection.collapsed(offset: 1));
      final sent = TextEditingValue.fromJSON(tester.testTextInput.editingState!.cast<String, dynamic>());
      expect(sent.selection, const TextSelection.collapsed(offset: 1), reason: 'what the browser’s field is told');
      tester.testTextInput.updateEditingValue(sent.replaced(sent.selection, '3'));
      await tester.pump(const Duration(minutes: 2));
      expect(value(tester).text, '132');
      expect('${drafts.last['answers']}', contains('132'));
      await close(tester);
    }

    testWidgets('stays where it was when the window is back', (tester) async {
      await write(tester, exam: _covers);
      view(tester, ViewFocusState.unfocused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(examBlurDelay);
      await tester.pump();
      expect(focusCover, findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      view(tester, ViewFocusState.focused);
      await tester.pump(examBlurSettle);
      await tester.pumpAndSettle();
      expect(focusCover, findsNothing);
      await goesOn(tester);
    }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.macOS}));

    testWidgets('also when the window was hidden: the field has the focus back before the cover is drawn', (tester) async {
      await write(tester, exam: _covers);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      view(tester, ViewFocusState.unfocused);
      await tester.idle();
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.idle();
      // The view loses the focus once more and gets it back, all before the next frame.
      view(tester, ViewFocusState.unfocused);
      await tester.idle();
      view(tester, ViewFocusState.focused);
      await tester.idle();
      expect(value(tester).selection, const TextSelection(baseOffset: 0, extentOffset: 2), reason: 'the field selects all it holds');
      await tester.pump();
      expect(focusCover, findsOneWidget);
      await tester.pump(examBlurSettle);
      await tester.pumpAndSettle();
      expect(focusCover, findsNothing);
      await goesOn(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('and after the cover of full screen alone', (tester) async {
      await write(tester, exam: _asks);
      browser.full.value = false;
      await tester.pumpAndSettle();
      expect(cover, findsOneWidget);
      view(tester, ViewFocusState.focused);
      await tapKey(tester, 'exam-fullscreen-enter');
      expect(cover, findsNothing);
      await goesOn(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('one moved since the window was last left counts, not the older one', (tester) async {
      await write(tester, exam: _asks);
      tester.widget<EditableText>(answer).controller.selection = const TextSelection.collapsed(offset: 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      tester.widget<EditableText>(answer).controller.selection = const TextSelection.collapsed(offset: 1);
      await tester.pump();
      browser.full.value = false;
      await tester.pumpAndSettle();
      await tapKey(tester, 'exam-fullscreen-enter');
      await goesOn(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  testWidgets('both reasons: one cover with the full-screen button; the focus alone does not lift it', (tester) async {
    await openWindow(tester, exam: const {..._asks, 'cover_on_blur': true});
    await leaveWindow(tester);
    expect(focusCover, findsOneWidget);
    browser.full.value = false;
    await tester.pumpAndSettle();
    expect((focusCover.evaluate().length, cover.evaluate().length), (0, 1));
    expect(find.text('回到這個視窗以繼續作答'), findsNothing);
    expect(keyed('exam-fullscreen-enter'), findsOneWidget);
    expect(tester.widget<UButton>(keyed('exam-fullscreen-enter')).focusNode?.hasPrimaryFocus, isTrue);
    comeBack();
    await tester.pump(examBlurSettle);
    await tester.pumpAndSettle();
    expect(cover, findsOneWidget);
    expect(question, findsNothing);
    await tapKey(tester, 'exam-fullscreen-enter');
    expect((focusCover.evaluate().length, cover.evaluate().length, question.evaluate().length), (0, 0, 1));
    await close(tester);
  });

  testWidgets('full screen refused: the line that the questions show is not on the cover', (tester) async {
    browser.grants = false;
    await openWindow(tester, exam: const {..._asks, 'cover_on_blur': true});
    await tapKey(tester, 'exam-fullscreen-enter');
    await tapKey(tester, 'exam-fullscreen-enter');
    expect(keyed('exam-fullscreen-refused'), findsOneWidget);
    await leaveWindow(tester);
    expect((focusCover.evaluate().length, keyed('exam-fullscreen-refused').evaluate().length), (1, 0));
    await close(tester);
  });

  testWidgets('lifted by the teacher while covered', (tester) async {
    await openWindow(tester);
    await tester.enterText(find.byType(TextField).first, 'because');
    await leaveWindow(tester);
    paper = {
      ...paper,
      'exam': {..._covers, 'cover_on_blur': false},
    };
    final read = api.calls('GET', '/activities/q1').length;
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_limits', 'id': 'other'});
    await tester.pumpAndSettle();
    expect((api.calls('GET', '/activities/q1').length, focusCover.evaluate().length), (read, 1));
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_limits', 'id': 'q1'});
    await tester.pumpAndSettle();
    expect(focusCover, findsNothing);
    expect(question, findsOneWidget);
    expect(find.text('because'), findsOneWidget);
    await close(tester);
  });

  testWidgets('time runs out while covered without the focus: what was written is handed in', (tester) async {
    await openWindow(tester, left: const Duration(seconds: 4));
    await tester.enterText(find.byType(TextField).first, 'because');
    await leaveWindow(tester);
    expect(focusCover, findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 5)));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(handedIn, hasLength(1));
    expect('${handedIn.single}', contains('because'));
    expect(focusCover, findsNothing);
    await close(tester);
  });

  testWidgets('not covered without the focus: exam-only session, phone App, handed-in paper, an exam that does not ask', (tester) async {
    Future<void> shows() async {
      await leaveWindow(tester);
      focus.onLifecycle(AppLifecycleState.hidden);
      await tester.pumpAndSettle();
      expect((focusCover.evaluate().length, question.evaluate().length), (0, 1));
      await close(tester);
      SharedPreferences.setMockInitialValues({});
      focused = true;
    }

    await openWindow(tester, extra: [examOnlySessionProvider.overrideWithValue(true)]);
    await shows();
    await openWindow(tester, windowed: false);
    await shows();
    await openWindow(tester, submission: handedInJson, accept: false);
    await shows();
    await openWindow(tester, exam: monitoredExam);
    await shows();

    await openWindow(tester);
    await handIn(tester);
    await shows();
  });

  testWidgets('its own window: Windows covers and records the blur as before, a phone does neither', (tester) async {
    Future<void> blur(int covers) async {
      await open(tester, exam: _covers);
      final field = find.byType(TextField).first;
      await tester.enterText(field, 'because');
      FocusManager.instance.listenToApplicationLifecycleChangesIfSupported();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(examBlurDelay);
      await tester.pump(const Duration(seconds: 1));
      expect(focusCover.evaluate().length, covers);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(examBlurSettle);
      await tester.pumpAndSettle();
      expect(focusCover, findsNothing);
      expect(tester.widget<EditableText>(find.byType(EditableText).first).focusNode.hasFocus, isTrue, reason: 'back where the student was');
      await close(tester);
      expect([for (final e in of('blur')) e['count']], List.filled(covers, 1));
    }

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await blur(1);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      events.clear();
      SharedPreferences.setMockInitialValues({});
      await blur(0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
