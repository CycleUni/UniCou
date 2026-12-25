import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/features/exam/exam_native_protection.dart';
import 'package:unicou_app/features/exam/monitor_signals.dart';

import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show liveExam, openLive, receipt, studentApi, tapKey;
import 'exam_fixtures.dart';
import 'exam_monitor_test.dart' show monitoredExam;

const _method = MethodChannel(ExamProtection.channelName);
const _events = EventChannel(ExamProtection.eventsName);

/// The runner side: records setActive calls, answers [state] when protection turns on, and keeps the event sink.
class FakeRunner {
  FakeRunner(this.tester, {this.state = const {}}) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_method, (call) async {
      calls.add('${call.method}:${call.arguments}');
      return call.arguments == true ? state : null;
    });
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      _events,
      MockStreamHandler.inline(
        onListen: (_, events) {
          sink = events;
        },
        onCancel: (_) {
          sink = null;
        },
      ),
    );
  }
  final WidgetTester tester;
  final Map<String, Object?> state;
  final calls = <String>[];
  MockStreamHandlerEventSink? sink;

  void dispose() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_method, null);
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(_events, null);
  }
}

final _now = DateTime.now().millisecondsSinceEpoch;

/// A student on a paper the teacher monitors (SDD §22.68: the only papers the native protection covers).
Future<FakeApi> monitoredApi(Routes extra) => studentApi(
  {
    'POST /activities/q1/monitor-events': (o) async => json({'stored': 1, 'suspicious_after_ms': 5000}),
    ...extra,
  },
  exam: examJson(
    student: true,
    items: [
      examItem('i2', type: 'text', withKey: false),
      examItem('i1', withKey: false),
    ],
    endsAt: _now + 600000,
    mySubmission: submissionJson(),
    exam: monitoredExam,
  ),
);

/// Opens the monitored paper and accepts the monitor's notice.
Future<void> openMonitored(WidgetTester tester, FakeApi api) async {
  await openLive(tester, api, [liveExam()]);
  await tester.pumpAndSettle();
  await tapKey(tester, 'exam-monitor-accept');
}

void main() {
  late List<MonitorSignal> heard;
  setUp(() {
    SharedPreferences.setMockInitialValues({}); // the monitor's notice is asked again in every test
    heard = [];
    final sub = monitorSignals.listen(heard.add);
    addTearDown(sub.cancel);
  });

  group('ExamProtection', () {
    testWidgets('turns on and off once each; native events become monitor signals only while on', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      final p = ExamProtection();
      await p.setActive(true);
      await p.setActive(true);
      expect(runner.calls, ['setActive:true']);
      expect(runner.sink, isNotNull);
      runner.sink!.success('screenshot');
      runner.sink!.success('multi_window');
      runner.sink!.success('recording');
      runner.sink!.success('something_new');
      await tester.pump();
      expect(heard, [MonitorSignal.screenshot, MonitorSignal.multiWindow, MonitorSignal.recording]);

      await p.setActive(false);
      expect(runner.calls, ['setActive:true', 'setActive:false']);
      expect(runner.sink, isNull);
    });

    testWidgets('already in split screen or being recorded when it turns on: reported once', (tester) async {
      final runner = FakeRunner(tester, state: {'multi_window': true, 'recording': true});
      addTearDown(runner.dispose);
      await ExamProtection().setActive(true);
      await tester.pump();
      expect(heard, [MonitorSignal.multiWindow, MonitorSignal.recording]);
    });

    testWidgets('no runner support (an old build): nothing breaks and nothing is reported', (tester) async {
      // A runner without the channel answers every call with MissingPluginException.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_method, (_) async => throw MissingPluginException());
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_method, null));
      final p = ExamProtection();
      await p.setActive(true);
      await p.setActive(false);
      expect(heard, isEmpty);
    });

    testWidgets('the Web does nothing', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      await ExamProtection(supported: false).setActive(true);
      expect(runner.calls, isEmpty);
    });
  });

  group('Windows: the window is left out of captures', () {
    testWidgets('on while a monitored paper is open; there are no events to listen to', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      await openMonitored(tester, await monitoredApi(const {}));
      expect(runner.calls, ['setActive:true']);
      expect(runner.sink, isNull);
      await tester.pumpWidget(const SizedBox());
      expect(runner.calls, ['setActive:true', 'setActive:false']);
      await tester.pump(const Duration(minutes: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('off when the page crashes', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      Widget page({required bool crash}) =>
          ProviderScope(child: Builder(builder: (_) => crash ? throw StateError('page') : const NativeExamGuard(active: true)));
      await tester.pumpWidget(page(crash: false));
      expect(runner.calls, ['setActive:true']);
      await tester.pumpWidget(page(crash: true));
      expect(tester.takeException(), isStateError);
      await tester.pump();
      expect(runner.calls, ['setActive:true', 'setActive:false']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('off when nobody is signed in any more, whatever became of the page', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(examProtectionProvider).guard(Object(), true);
      container.read(authStateProvider.notifier).set(const SignedOut());
      await tester.pump();
      expect(runner.calls, ['setActive:true', 'setActive:false']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('stays on when one paper takes the place of another', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      Widget page(int n) => ProviderScope(child: NativeExamGuard(key: ValueKey(n), active: true));
      await tester.pumpWidget(page(1));
      await tester.pumpWidget(page(2));
      expect(runner.calls, ['setActive:true']);
      await tester.pumpWidget(const SizedBox());
      expect(runner.calls, ['setActive:true', 'setActive:false']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('isPartialWindow (iPad Split View, Slide Over, Stage Manager)', () {
    test('full screen in either orientation is not partial; a split or a smaller window is', () {
      const screen = Size(2048, 2732);
      expect(isPartialWindow(const Size(2048, 2732), screen), isFalse);
      // The display may keep its portrait size while the App is turned.
      expect(isPartialWindow(const Size(2732, 2048), screen), isFalse);
      expect(isPartialWindow(const Size(2046, 2732), screen), isFalse);
      expect(isPartialWindow(const Size(1366, 2048), screen), isTrue);
      expect(isPartialWindow(const Size(640, 2048), screen), isTrue);
      expect(isPartialWindow(const Size(1600, 1200), screen), isTrue);
      expect(isPartialWindow(const Size(2048, 2732), Size.zero), isFalse);
    });
  });

  group('on the exam page', () {
    testWidgets('a paper without the monitor never turns it on (screenshots allowed)', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      await openLive(tester, await studentApi(const {}), [liveExam()]);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exam-submit')), findsOneWidget);
      expect(runner.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      expect(runner.calls, isEmpty);
    });

    testWidgets('monitored: off during the notice, on once accepted, off once handed in and when the page is left', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      final api = await monitoredApi({'POST /activities/q1/submission': (o) async => json(receipt())});
      await openLive(tester, api, [liveExam()]);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exam-monitor-gate')), findsOneWidget);
      expect(runner.calls, isEmpty);
      await tapKey(tester, 'exam-monitor-accept');
      expect(runner.calls, ['setActive:true']);

      await tapKey(tester, 'item1-exam-option-0');
      await tapKey(tester, 'exam-submit');
      await tester.tap(find.byKey(const ValueKey('exam-hand-in')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exam-submitted')), findsOneWidget);
      expect(runner.calls, ['setActive:true', 'setActive:false']);

      await tester.pumpWidget(const SizedBox());
      expect(runner.calls, ['setActive:true', 'setActive:false']);
    });

    testWidgets('monitored: leaving the page while answering turns it off', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      await openMonitored(tester, await monitoredApi(const {}));
      expect(runner.calls, ['setActive:true']);
      await tester.pumpWidget(const SizedBox());
      expect(runner.calls, ['setActive:true', 'setActive:false']);
    });

    testWidgets('iPad: shown beside another app while answering is reported once per time', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      await openMonitored(tester, await monitoredApi(const {}));
      final view = tester.view;
      final full = view.physicalSize;
      final split = Size(full.width / 2, full.height);
      view.display.size = full;
      addTearDown(view.display.resetSize);
      await tester.pump();
      expect(heard, isEmpty);
      view.physicalSize = split;
      await tester.pump();
      view.physicalSize = Size(full.width / 3, full.height);
      await tester.pump(const Duration(seconds: 1));
      expect(heard, [MonitorSignal.multiWindow]);
      view.physicalSize = full;
      await tester.pump();
      view.physicalSize = split;
      await tester.pump(const Duration(seconds: 1));
      expect(heard, [MonitorSignal.multiWindow, MonitorSignal.multiWindow]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1)); // the monitor's last send after the page goes
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('iPhone Duo: folding or opening it while answering is not split view', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      await openMonitored(tester, await monitoredApi(const {}));
      final view = tester.view;
      final inner = view.physicalSize;
      final outer = Size(inner.width * 0.7, inner.height * 0.9);
      view.display.size = inner;
      addTearDown(view.display.resetSize);
      await tester.pump();
      // The window is the outer screen's first, the display follows; and back.
      view.physicalSize = outer;
      await tester.pump(const Duration(milliseconds: 400));
      view.display.size = outer;
      await tester.pump(const Duration(seconds: 2));
      view.physicalSize = inner;
      await tester.pump(const Duration(milliseconds: 400));
      view.display.size = inner;
      await tester.pump(const Duration(seconds: 2));
      expect(heard, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
