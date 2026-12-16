import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/exam/exam_native_protection.dart';
import 'package:unicou_app/features/exam/monitor_signals.dart';

import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show liveExam, openLive, receipt, studentApi, tapKey;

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

void main() {
  late List<MonitorSignal> heard;
  setUp(() {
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
    testWidgets('on while the paper can be answered, off once handed in and when the page is left', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      final api = await studentApi({'POST /activities/q1/submission': (o) async => json(receipt())});
      await openLive(tester, api, [liveExam()]);
      expect(runner.calls, ['setActive:true']);

      await tapKey(tester, 'item1-exam-option-0');
      await tapKey(tester, 'exam-submit');
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exam-submitted')), findsOneWidget);
      expect(runner.calls, ['setActive:true', 'setActive:false']);

      await tester.pumpWidget(const SizedBox());
      expect(runner.calls, ['setActive:true', 'setActive:false']);
    });

    testWidgets('leaving the page while answering turns it off', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      await openLive(tester, await studentApi(const {}), [liveExam()]);
      expect(runner.calls, ['setActive:true']);
      await tester.pumpWidget(const SizedBox());
      expect(runner.calls, ['setActive:true', 'setActive:false']);
    });

    testWidgets('iPad: shown beside another app while answering is reported once per time', (tester) async {
      final runner = FakeRunner(tester);
      addTearDown(runner.dispose);
      await openLive(tester, await studentApi(const {}), [liveExam()]);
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
      await tester.pump();
      expect(heard, [MonitorSignal.multiWindow]);
      view.physicalSize = full;
      await tester.pump();
      view.physicalSize = split;
      await tester.pump();
      expect(heard, [MonitorSignal.multiWindow, MonitorSignal.multiWindow]);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
