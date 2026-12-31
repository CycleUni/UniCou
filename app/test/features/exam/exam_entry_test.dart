// The page before an exam: who I am and which exam this is, then Start. A student's read of an open exam starts it at
// the server, so what matters most is that nothing asks for the paper before that.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/exam/exam_entry.dart';
import 'package:unicou_app/features/exam/exam_fullscreen.dart';
import 'package:unicou_app/features/seb/exam_protection.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show liveExam, studentApi, tapKey;
import 'exam_fixtures.dart';
import 'exam_fullscreen_test.dart' show FakeExamBrowser;

final _now = DateTime.now().millisecondsSinceEpoch;
const _path = 'GET /activities/q1/exam-entry';

Map<String, Object?> entryJson({
  String state = 'ready',
  int runNo = 1,
  String? studentNo = 'S001',
  bool monitor = false,
  bool fullscreen = false,
  bool cover = false,
  bool watermark = false,
  int? endsAt = 0,
}) => {
  'state': state,
  'run_no': runNo,
  'title': '期中考',
  'course_title': '統計學',
  'display_name': '林同學',
  'student_no': studentNo,
  'email': 'lin@school.test',
  'question_count': 20,
  'ends_at': endsAt == 0 ? _now + 600000 : endsAt,
  'monitor': monitor,
  'monitor_fullscreen': fullscreen,
  'cover_on_blur': cover,
  'watermark': watermark,
};

final _entry = find.byKey(const ValueKey('exam-entry'));
final _paper = find.text('說明理由');

int _papers(FakeApi api) => api.calls('GET', '/activities/q1').length;

Future<void> _open(
  WidgetTester tester,
  FakeApi api, {
  String location = '/courses/c1/exam/q1',
  List<Object>? live,
  Size size = const Size(600, 1800),
  List<Override> extra = const [],
}) async {
  await bootApp(tester, api, location: location, settle: false, size: size, extra: extra);
  await connectLive(tester, api, activities: live ?? [liveExam()]);
  await tester.pumpAndSettle();
}

/// Takes the page away so its countdowns and timers end with the test.
Future<void> _done(WidgetTester tester) => tester.pumpWidget(const SizedBox());

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final (name, location) in [('exam page', '/courses/c1/exam/q1'), ('activity page', '/courses/c1/activities/q1')]) {
    testWidgets('$name: who I am and which exam, and no paper before Start', (tester) async {
      final api = await studentApi({_path: (o) async => json(entryJson())});
      await _open(tester, api, location: location);
      expect(_entry, findsOneWidget);
      for (final t in ['期中考', '統計學', '林同學', 'S001', 'lin@school.test', '20']) {
        expect(find.text(t), findsWidgets, reason: t);
      }
      expect(_paper, findsNothing);
      expect(_papers(api), 0);

      await tapKey(tester, 'exam-entry-start');
      expect(_entry, findsNothing);
      expect(_paper, findsOneWidget);
      expect(_papers(api), 1);
      await _done(tester);
    });
  }

  testWidgets('the whole page scrolls, also beside the text in its middle', (tester) async {
    final api = await studentApi({_path: (o) async => json(entryJson())});
    await _open(tester, api, size: const Size(1400, 420));
    final title = find.descendant(of: _entry, matching: find.text('期中考'));
    final before = tester.getTopLeft(title).dy;
    // Far left of the column, where only the page's ground is.
    await tester.dragFrom(tester.getTopLeft(_entry) + const Offset(40, 200), const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(title).dy, lessThan(before - 50));
    await _done(tester);
  });

  testWidgets('exam-only session: the same page, and leaving signs out', (tester) async {
    final api = await studentApi({
      _path: (o) async => json(entryJson()),
      'GET /me': (o) async => json({
        ...meJson(id: 's1', role: 'student'),
        'exam_session': {'activity_id': 'q1', 'course_id': 'c1', 'ends_at': _now + 3600000},
      }),
      'POST /auth/logout': (o) async => const FakeResponse(204),
    });
    final c = await bootApp(tester, api, location: '/', settle: false, size: const Size(600, 1800));
    await connectLive(tester, api, activities: [liveExam()]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-session-page')), findsOneWidget);
    expect(_entry, findsOneWidget);
    expect(_papers(api), 0);
    await tapKey(tester, 'exam-entry-leave');
    expect(c.read(authStateProvider), isA<SignedOut>());
    expect(_papers(api), 0);
    await _done(tester);
  });

  testWidgets('"not you?" goes back to where the page came from, without starting', (tester) async {
    final api = await studentApi({_path: (o) async => json(entryJson())});
    final c = await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1800));
    await connectLive(tester, api, activities: [liveExam()]);
    await tester.pumpAndSettle();
    await tapKey(tester, 'exam-entry-leave');
    expect(c.read(routerProvider).routerDelegate.currentConfiguration.uri.path, '/courses/c1/live');
    expect(_papers(api), 0);
    await _done(tester);
  });

  for (final state in ['started', 'submitted', 'unavailable', 'not_exam']) {
    testWidgets('$state: straight to what the page showed before', (tester) async {
      final api = await studentApi({_path: (o) async => json(entryJson(state: state))});
      await _open(
        tester,
        api,
        live: [if (state == 'unavailable') liveActivity(kind: 'exam', phase: 'closed') else liveExam()],
      );
      expect(_entry, findsNothing);
      expect(_papers(api), 1);
      await _done(tester);
    });
  }

  testWidgets('a server without the request: straight to the paper', (tester) async {
    final api = await studentApi({_path: (o) async => FakeResponse.error(404, 'common.errNotFound')});
    await _open(tester, api);
    expect(_paper, findsOneWidget);
    await _done(tester);
  });

  testWidgets('no student number says so and does not stop me', (tester) async {
    final api = await studentApi({_path: (o) async => json(entryJson(studentNo: null, endsAt: null))});
    await _open(
      tester,
      api,
      live: [
        {...liveActivity(kind: 'exam'), 'ends_at': null},
      ],
    );
    expect(find.text('未設定'), findsOneWidget);
    expect(find.text('不限時'), findsOneWidget);
    await tapKey(tester, 'exam-entry-start');
    expect(_paper, findsOneWidget);
    await _done(tester);
  });

  testWidgets('a proctored exam: its notice is on this page, and one tap accepts and starts', (tester) async {
    const monitored = {'shuffle_items': false, 'shuffle_options': false, 'multi_scoring': 'all_or_nothing', 'monitor': true};
    final api = await studentApi({
      _path: (o) async => json(entryJson(monitor: true)),
      'POST /activities/q1/monitor-events': (o) async => json({'accepted': 1}),
    }, exam: examJson(student: true, exam: monitored, endsAt: _now + 600000, mySubmission: submissionJson()));
    await _open(tester, api);
    expect(find.text('本考卷開啟作答監控'), findsOneWidget);
    expect(api.calls('POST', '/activities/q1/monitor-events'), isEmpty);
    await tapKey(tester, 'exam-entry-start');
    expect(find.byKey(const ValueKey('exam-monitor-gate')), findsNothing);
    expect(_paper, findsOneWidget);
    expect(api.calls('POST', '/activities/q1/monitor-events'), isNotEmpty);
    await _done(tester);
  });

  Future<AppLocalizations> zh() => AppLocalizations.delegate.load(const Locale('zh', 'TW'));

  test('the notice names what this device does: a cover off phones, printing and several screens on the Web only', () async {
    final l10n = await zh();
    List<String> lines({required bool web, bool cover = true, bool watermark = true}) =>
        examMonitorLines(l10n, fullscreen: false, cover: cover, watermark: watermark, web: web);
    final web = lines(web: true);
    for (final line in [
      l10n.examMonitorGateCover,
      l10n.examMonitorGateWatermark,
      l10n.examMonitorGatePrint,
      l10n.examMonitorGateScreens,
      l10n.examMonitorGateItems,
    ]) {
      expect(web, contains(line));
    }
    final phone = lines(web: false);
    expect(phone, containsAll([l10n.examMonitorGateWatermark, l10n.examMonitorGateItems]));
    for (final line in [l10n.examMonitorGateCover, l10n.examMonitorGatePrint, l10n.examMonitorGateScreens]) {
      expect(phone, isNot(contains(line)));
    }
    final plain = lines(web: true, cover: false, watermark: false);
    expect(plain, isNot(contains(l10n.examMonitorGateCover)));
    expect(plain, isNot(contains(l10n.examMonitorGateWatermark)));
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final desktop = lines(web: false);
    expect(desktop, contains(l10n.examMonitorGateCover));
    expect(desktop, isNot(contains(l10n.examMonitorGatePrint)));
    debugDefaultTargetPlatformOverride = null;
  });

  for (final limited in [true, false]) {
    testWidgets('the entry notice ${limited ? 'names' : 'leaves out'} the cover, the watermark and full screen', (tester) async {
      final l10n = await zh();
      final api = await studentApi({
        _path: (o) async => json(entryJson(monitor: true, fullscreen: limited, cover: limited, watermark: limited)),
      });
      await _open(tester, api, extra: [examBrowserProvider.overrideWithValue(FakeExamBrowser())]);
      for (final line in [l10n.examMonitorGateCover, l10n.examMonitorGateWatermark, l10n.examMonitorGateFullscreen]) {
        expect(find.text('• $line'), limited ? findsOneWidget : findsNothing, reason: line);
      }
      for (final line in [l10n.examMonitorGatePrint, l10n.examMonitorGateScreens, l10n.examMonitorGateItems]) {
        expect(find.text('• $line'), findsOneWidget, reason: line);
      }
      await _done(tester);
    });
  }

  testWidgets('exam-only session: no cover is promised, the watermark is', (tester) async {
    final l10n = await zh();
    final api = await studentApi({
      _path: (o) async => json(entryJson(monitor: true, cover: true, watermark: true)),
      'GET /me': (o) async => json({
        ...meJson(id: 's1', role: 'student'),
        'exam_session': {'activity_id': 'q1', 'course_id': 'c1', 'ends_at': _now + 3600000},
      }),
    });
    await bootApp(
      tester,
      api,
      location: '/',
      settle: false,
      size: const Size(600, 1800),
      extra: [examBrowserProvider.overrideWithValue(FakeExamBrowser())],
    );
    await connectLive(tester, api, activities: [liveExam()]);
    await tester.pumpAndSettle();
    expect(find.text('• ${l10n.examMonitorGateWatermark}'), findsOneWidget);
    expect(find.text('• ${l10n.examMonitorGateCover}'), findsNothing);
    await _done(tester);
  });

  testWidgets('limits lifted while I am on this page: the notice follows quietly, and Start asks for no full screen', (tester) async {
    final l10n = await zh();
    final browser = FakeExamBrowser();
    var answer = json(entryJson(monitor: true, fullscreen: true, cover: true, watermark: true));
    Completer<void>? slow;
    final api = await studentApi({
      _path: (o) async {
        await slow?.future;
        return answer;
      },
      'POST /activities/q1/monitor-events': (o) async => json({'accepted': 1}),
    });
    await _open(tester, api, size: const Size(600, 500), extra: [examBrowserProvider.overrideWithValue(browser)]);
    int looks() => api.calls('GET', '/activities/q1/exam-entry').length;
    Finder line(String text) => find.text('• $text');
    Future<void> hint(String id) async {
      api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exam_limits', 'id': id});
      await tester.pumpAndSettle();
    }

    final scroll = tester.state<ScrollableState>(find.descendant(of: _entry, matching: find.byType(Scrollable)).first).position;
    scroll.jumpTo(120);
    await tester.pumpAndSettle();
    final before = looks();
    await hint('other');
    expect(looks(), before);

    // A look that fails leaves the page as it is.
    answer = FakeResponse.error(503, 'common.errUnavailable');
    await hint('q1');
    expect(looks(), before + 1);
    expect(line(l10n.examMonitorGateFullscreen), findsOneWidget);

    answer = json(entryJson(monitor: true));
    slow = Completer();
    await hint('q1');
    expect(looks(), before + 2);
    expect(line(l10n.examMonitorGateFullscreen), findsOneWidget, reason: 'the page stays while it is read again');
    slow.complete();
    await tester.pumpAndSettle();
    for (final gone in [l10n.examMonitorGateFullscreen, l10n.examMonitorGateCover, l10n.examMonitorGateWatermark]) {
      expect(line(gone), findsNothing, reason: gone);
    }
    expect(scroll.pixels, 120);
    expect(_papers(api), 0);

    await tester.ensureVisible(find.byKey(const ValueKey('exam-entry-start')));
    await tapKey(tester, 'exam-entry-start');
    expect(browser.asked, 0);
    expect(_paper, findsOneWidget);
    // From here the paper reads itself.
    final papers = _papers(api);
    await hint('q1');
    expect((looks(), _papers(api)), (before + 2, papers + 1));
    await _done(tester);
  });

  testWidgets('started elsewhere: the paper’s own notice names the cover and the watermark too', (tester) async {
    final l10n = await zh();
    const monitored = {'multi_scoring': 'all_or_nothing', 'monitor': true, 'cover_on_blur': true, 'watermark': true};
    final api = await studentApi({
      _path: (o) async => json(entryJson(state: 'started', monitor: true)),
    }, exam: examJson(student: true, exam: monitored, endsAt: _now + 600000, mySubmission: submissionJson()));
    await _open(tester, api, extra: [examBrowserProvider.overrideWithValue(FakeExamBrowser())]);
    expect(find.byKey(const ValueKey('exam-monitor-gate')), findsOneWidget);
    expect(find.text('• ${l10n.examMonitorGateCover}'), findsOneWidget);
    expect(find.text('• ${l10n.examMonitorGateWatermark}'), findsOneWidget);
    await _done(tester);
  });

  testWidgets('cannot be read: an error with a retry, never the paper', (tester) async {
    var down = true;
    final api = await studentApi({_path: (o) async => down ? FakeResponse.error(503, 'common.errUnavailable') : json(entryJson())});
    await _open(tester, api);
    expect(find.byKey(const ValueKey('exam-entry-error')), findsOneWidget);
    expect(_papers(api), 0);
    down = false;
    await tester.tap(find.text('重試').last);
    await tester.pumpAndSettle();
    expect(_entry, findsOneWidget);
    await _done(tester);
  });

  testWidgets('pressed Start here before: a failing look does not keep me out, nor ask again', (tester) async {
    SharedPreferences.setMockInitialValues({'uc.v1.u.s1.exam_started.q1': '1'});
    final api = await studentApi({_path: (o) async => FakeResponse.error(503, 'common.errUnavailable')});
    await _open(tester, api);
    expect(_paper, findsOneWidget);
    await _done(tester);
  });

  testWidgets('another account on this device, or another run, is asked', (tester) async {
    SharedPreferences.setMockInitialValues({'uc.v1.u.s2.exam_started.q1': '2', 'uc.v1.u.s1.exam_started.q1': '1'});
    final api = await studentApi({_path: (o) async => json(entryJson(runNo: 2))});
    await _open(tester, api, live: [liveActivity(kind: 'exam', runNo: 2)]);
    expect(_entry, findsOneWidget);
    expect(_papers(api), 0);
    await _done(tester);
  });

  testWidgets('the exam opens while its "not yet" page shows: this page, not the questions', (tester) async {
    var state = 'unavailable';
    final api = await studentApi({
      _path: (o) async => json(entryJson(state: state)),
    }, exam: examJson(student: true, status: 'scheduled', items: const []));
    await _open(tester, api, live: const []);
    expect(_entry, findsNothing);
    final before = _papers(api);
    state = 'ready';
    api.live.last.push(
      'snapshot',
      seq: 2,
      ts: _now,
      data: {
        'server_now': 0,
        'attendance': const <Object>[],
        'activities': [liveExam()],
      },
    );
    await tester.pumpAndSettle();
    expect(_entry, findsOneWidget);
    expect(_papers(api), before);
    await _done(tester);
  });

  for (final (name, first) in [
    ('not open yet', () => json(entryJson(state: 'unavailable'))),
    ('nothing to see yet', () => FakeResponse.error(404, 'common.errNotFound')),
  ]) {
    testWidgets('$name when asked, open in the first snapshot: this page, not the questions', (tester) async {
      var opened = false;
      final api = await studentApi({_path: (o) async => opened ? json(entryJson()) : first()});
      await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1800));
      await pumpFrames(tester);
      expect(api.calls('GET', '/activities/q1/exam-entry'), hasLength(1));
      final before = _papers(api);
      opened = true;
      await connectLive(tester, api, activities: [liveExam()]);
      await tester.pumpAndSettle();
      expect(_entry, findsOneWidget);
      expect(_papers(api), before);
      await _done(tester);
    });
  }

  testWidgets('it opens while the first look is still under way: looks again before anything else', (tester) async {
    final slow = Completer<void>();
    var asked = 0;
    final api = await studentApi({
      _path: (o) async {
        if (++asked > 1) return json(entryJson());
        await slow.future;
        return json(entryJson(state: 'unavailable'));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1800));
    await connectLive(tester, api, activities: [liveExam()], settle: false);
    slow.complete();
    await tester.pumpAndSettle();
    expect(_entry, findsOneWidget);
    expect(_papers(api), 0);
    await _done(tester);
  });

  testWidgets('a look that keeps saying no is not repeated for the same opening', (tester) async {
    final api = await studentApi({_path: (o) async => FakeResponse.error(404, 'common.errNotFound')});
    await _open(tester, api);
    await tester.pump(const Duration(seconds: 30));
    expect(api.calls('GET', '/activities/q1/exam-entry').length, lessThanOrEqualTo(2));
    await _done(tester);
  });

  for (final started in [false, true]) {
    testWidgets('${started ? 'started elsewhere' : 'Start'}: remembered on this device', (tester) async {
      final api = await studentApi({_path: (o) async => json(entryJson(state: started ? 'started' : 'ready'))});
      await _open(tester, api);
      if (!started) await tapKey(tester, 'exam-entry-start');
      expect(await const ExamEntryStore().startedRun('s1', 'q1'), 1);
      await _done(tester);
    });
  }

  testWidgets('the paper could not be read and I retry once it may be started: this page first', (tester) async {
    var ready = false;
    final api = await studentApi({
      _path: (o) async => json(entryJson(state: ready ? 'ready' : 'unavailable')),
      'GET /activities/q1': (o) async => FakeResponse.error(503, 'common.errUnavailable'),
    });
    await _open(
      tester,
      api,
      live: [liveActivity(kind: 'exam', phase: 'closed')],
    );
    final before = _papers(api);
    ready = true;
    await tester.tap(find.text('重試').last);
    await tester.pumpAndSettle();
    expect(_entry, findsOneWidget);
    expect(_papers(api), before);
    await _done(tester);
  });

  testWidgets('a new run while my old paper shows is confirmed again', (tester) async {
    var e = entryJson(state: 'submitted');
    final api = await studentApi({_path: (o) async => json(e)});
    await _open(tester, api);
    final before = _papers(api);
    e = entryJson(runNo: 2);
    api.live.last.push(
      'snapshot',
      seq: 2,
      ts: _now,
      data: {
        'server_now': 0,
        'attendance': const <Object>[],
        'activities': [liveActivity(kind: 'exam', runNo: 2)],
      },
    );
    await tester.pumpAndSettle();
    expect(_entry, findsOneWidget);
    expect(_papers(api), before);
    await _done(tester);
  });

  testWidgets('the exam ends while I wait here: the paper’s own page says so', (tester) async {
    var state = 'ready';
    final api = await studentApi({
      _path: (o) async => json(entryJson(state: state)),
    }, exam: examJson(student: true, status: 'closed', items: const []));
    await _open(tester, api);
    expect(_entry, findsOneWidget);
    state = 'unavailable';
    api.live.last.push(
      'snapshot',
      seq: 2,
      ts: _now,
      data: {'server_now': 0, 'attendance': const <Object>[], 'activities': const <Object>[]},
    );
    await tester.pumpAndSettle();
    expect(_entry, findsNothing);
    await _done(tester);
  });

  testWidgets('the time left lines up with the values above it', (tester) async {
    final api = await studentApi({_path: (o) async => json(entryJson())});
    await _open(tester, api);
    final right = tester.getTopRight(find.byKey(const ValueKey('exam-entry-name'))).dx;
    expect(tester.getTopRight(find.byKey(const ValueKey('countdown'))).dx, moreOrLessEquals(right, epsilon: 1));
    await _done(tester);
  });

  testWidgets('time already up: no Start', (tester) async {
    final past = _now - 5000;
    final api = await studentApi({_path: (o) async => json(entryJson(endsAt: past))});
    await _open(tester, api, live: [liveExam(endsAt: past)]);
    expect(find.byKey(const ValueKey('exam-entry-start')), findsNothing);
    expect(find.byKey(const ValueKey('exam-entry-over')), findsOneWidget);
    await _done(tester);
  });

  testWidgets('a small phone with large text: nothing overflows and Start can be reached', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = await studentApi({_path: (o) async => json(entryJson(monitor: true))});
    await _open(tester, api, size: const Size(320, 568));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('exam-entry-start')));
    await _done(tester);
  });
}
