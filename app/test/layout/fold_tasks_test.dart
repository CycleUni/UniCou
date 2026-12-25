// What a fold, a rotation or a resize must not lose, part two (SDD §22.84): answers, the camera, open menus and sheets;
// and the small things of foldables and tablets: exam text input, the screen staying on, ⌘ digits, the iPhone's fold.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/layout/ios_fold.dart';
import 'package:unicou_app/core/platform/keep_awake.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/features/attendance/scan_panel.dart';
import 'package:unicou_app/features/live/live_console.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../features/attendance/check_in_camera_test.dart' show Cameras;
import '../features/exam/exam_answer_test.dart' show liveExam, openLive, studentApi;
import '../helpers/activity_fixtures.dart';
import '../helpers/attendance_fixtures.dart';
import '../helpers/fake_api.dart';
import '../helpers/fold.dart';
import '../helpers/pump.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> resize(WidgetTester tester, Size size, {bool half = false, bool tabletop = false}) async {
    tester.view
      ..physicalSize = size * tester.view.devicePixelRatio
      ..displayFeatures = [if (half || tabletop) halfOpenFold(size, tabletop: tabletop)];
    addTearDown(tester.view.reset);
    await pumpFrames(tester);
  }

  Future<void> fold(WidgetTester tester, void Function(String at) check) async {
    for (final (size, half, tabletop) in [
      (foldOpen, false, false),
      (foldOpen, true, false),
      (foldOpen, false, true),
      (foldClosed, false, false),
      (Size(foldClosed.height, foldClosed.width), false, false),
      (const Size(1194, 834), false, false),
      (foldClosed, false, false),
    ]) {
      await resize(tester, size, half: half, tabletop: tabletop);
      expect(tester.takeException(), isNull, reason: '$size');
      check('$size half=$half tabletop=$tabletop');
    }
  }

  String typed(WidgetTester tester, String key) =>
      tester.widget<EditableText>(find.descendant(of: _key(key), matching: find.byType(EditableText))).controller.text;

  testWidgets('an exam: the half-written answer and the ticked option stay', (tester) async {
    await openLive(tester, await studentApi(const {}), [liveExam()]);
    await tester.pumpAndSettle();
    await resize(tester, foldClosed);
    await tester.enterText(_key('exam-text'), '因為需求');
    await tester.ensureVisible(_key('item1-exam-option-0'));
    await tester.tap(_key('item1-exam-option-0'));
    await pumpFrames(tester);
    await fold(tester, (at) {
      expect(typed(tester, 'exam-text'), '因為需求', reason: at);
      expect(find.textContaining(RegExp('2 ?/ ?2')), findsWidgets, reason: at);
    });
    // Held like a book, the paper is on one side of the fold.
    await resize(tester, foldOpen, half: true);
    expect(tester.getRect(_key('exam-text')).right, lessThanOrEqualTo(foldOpen.width / 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a question in class: the half-written answer stays', (tester) async {
    final api = await signedInApi(
      activityRoutes(role: 'student'),
      me: meJson(id: 's1', role: 'student'),
    );
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, activities: [liveActivity(type: 'text')]);
    await tester.enterText(_key('answer-text'), '打到一半');
    await fold(tester, (at) => expect(typed(tester, 'answer-text'), '打到一半', reason: at));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('check-in: one camera all the way, on the upper half of a device standing on a table', (tester) async {
    final cameras = Cameras();
    final api = await signedInApi(
      attendanceRoutes(role: 'student'),
      me: meJson(id: 's1', role: 'student'),
    );
    api.attendanceCamera = cameras.value;
    await bootApp(tester, api, location: '/courses/c1/attendance/check-in', settle: false);
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    expect(cameras.on, 1);
    await tester.enterText(_key('attend-code'), '12');
    await fold(tester, (at) {
      expect(cameras.opened, hasLength(1), reason: at);
      expect(cameras.on, 1, reason: at);
      expect(typed(tester, 'attend-code'), '12', reason: at);
    });
    // Held like a book: nothing lies across the fold.
    await resize(tester, foldOpen, half: true);
    expect(tester.getRect(_key('attend-code')).right, lessThanOrEqualTo(foldOpen.width / 2));
    expect(tester.getRect(find.byType(ScanPanel)).right, lessThanOrEqualTo(foldOpen.width / 2));
    await resize(tester, foldOpen, tabletop: true);
    final middle = foldOpen.height / 2;
    expect(tester.getRect(find.byType(ScanPanel)).bottom, lessThanOrEqualTo(middle));
    expect(tester.getRect(_key('attend-code')).top, greaterThanOrEqualTo(middle));
    expect(tester.getRect(_key('fake-preview')).height, greaterThan(150));
    await tester.pumpWidget(const SizedBox());
    expect(cameras.on, 0);
  });

  testWidgets('the console keeps both panels, also where the second one is below the screen', (tester) async {
    final api = await signedInApi(activityRoutes());
    await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false, size: foldOpen);
    await connectLive(tester, api, activities: [liveActivity()]);
    await pumpFrames(tester);
    State panel() => tester.state(find.byWidgetPredicate((w) => '${w.runtimeType}' == '_ResponsesPanel', skipOffstage: false));
    expect(find.byType(ActivityConsole), findsOneWidget);
    final before = panel();
    // Its own, not the one of the page underneath (`/live`).
    await fold(tester, (at) => expect(before.mounted, isTrue, reason: at));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an open list stays inside the window when the device is folded under it', (tester) async {
    await pumpApp(
      tester,
      Align(
        alignment: const Alignment(0, 0.95),
        child: SizedBox(
          width: 300,
          child: USelect<int>(
            key: const ValueKey('select'),
            value: 3,
            options: [for (var i = 0; i < 40; i++) USelectOption(i, 'option $i')],
            onChanged: (_) {},
          ),
        ),
      ),
      size: foldOpen,
    );
    await tester.tap(_key('select'));
    await pumpFrames(tester);
    await fold(tester, (at) {
      final list = tester.getRect(find.ancestor(of: find.text('option 3').last, matching: find.byType(SingleChildScrollView)).first);
      final window = tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(list.top, greaterThanOrEqualTo(0), reason: at);
      expect(list.bottom, lessThanOrEqualTo(window.height), reason: at);
      expect(list.height, greaterThan(100), reason: at);
    });
  });

  testWidgets('a sheet stays open with what was typed, on one side of a half-open fold', (tester) async {
    await pumpApp(
      tester,
      Builder(
        builder: (context) => Center(
          child: UButton(
            key: const ValueKey('open'),
            onPressed: () => showUSheet<void>(
              context: context,
              builder: (_) => const Padding(
                padding: EdgeInsets.all(16),
                child: UTextField(key: ValueKey('in-sheet')),
              ),
            ),
            label: const Text('open'),
          ),
        ),
      ),
      size: foldOpen,
    );
    await tester.tap(_key('open'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('in-sheet'), '還在');
    await fold(tester, (at) => expect(typed(tester, 'in-sheet'), '還在', reason: at));
    await resize(tester, foldOpen, half: true);
    final box = tester.getRect(_key('in-sheet'));
    expect(box.right <= 426 || box.left >= 426, isTrue, reason: '$box');
  });

  testWidgets('a page of its own keeps clear of the status strip beside it, its head included', (tester) async {
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      UPage(
        title: const Text('title'),
        actions: [UButton(key: const ValueKey('action'), onPressed: () {}, label: const Text('action'))],
        strip: const SizedBox(key: ValueKey('strip'), height: 20, width: double.infinity),
        body: ListView(children: const [SizedBox(key: ValueKey('line'), height: 40)]),
      ),
      size: duoClosed,
    );
    expect(tester.getRect(_key('line')).right, duoClosed.width);
    tester.view.padding = FakeViewPadding(right: duoPadding.right * tester.view.devicePixelRatio);
    await tester.pump();
    for (final key in ['line', 'strip', 'action']) {
      expect(tester.getRect(_key(key)).right, lessThanOrEqualTo(duoClosed.width - duoPadding.right), reason: key);
    }
  });

  testWidgets('a dialog keeps clear of a camera cutout beside it, above it and of the home bar', (tester) async {
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      Builder(
        builder: (context) => UButton(
          key: const ValueKey('open'),
          onPressed: () => showUDialog<void>(
            context: context,
            builder: (_) => UDialog(
              title: const Text('title'),
              scrollable: true,
              content: Column(children: [for (var i = 0; i < 60; i++) Text('line $i')]),
              actions: [UButton(onPressed: () {}, label: const Text('ok'))],
            ),
          ),
          label: const Text('open'),
        ),
      ),
      size: const Size(700, 360),
    );
    final dpr = tester.view.devicePixelRatio;
    tester.view.padding = FakeViewPadding(left: 120 * dpr, top: 40 * dpr, bottom: 34 * dpr);
    await tester.pump();
    await tester.tap(_key('open'));
    await tester.pumpAndSettle();
    final frame = tester.getRect(find.descendant(of: find.byType(UDialog), matching: find.byType(DecoratedBox)).first);
    expect(frame.left, greaterThanOrEqualTo(120));
    expect(frame.top, greaterThanOrEqualTo(40));
    expect(frame.bottom, lessThanOrEqualTo(360 - 34));
  });

  group('text input', () {
    EditableText field(WidgetTester tester, String key) =>
        tester.widget<EditableText>(find.descendant(of: _key(key), matching: find.byType(EditableText)));

    testWidgets('an exam answer has none of the system writing help; handwriting still works', (tester) async {
      await openLive(tester, await studentApi(const {}), [liveExam()]);
      await tester.pumpAndSettle();
      final f = field(tester, 'exam-text');
      expect(f.autocorrect, isFalse);
      expect(f.smartQuotesType, SmartQuotesType.disabled);
      expect(f.smartDashesType, SmartDashesType.disabled);
      expect(f.enableIMEPersonalizedLearning, isFalse);
      expect(f.spellCheckConfiguration?.spellCheckEnabled ?? false, isFalse);
      // Not `false`: on Android that is a visible-password field, where Chinese input methods stop working.
      expect(f.enableSuggestions, isTrue);
      expect(f.stylusHandwritingEnabled, isTrue);
      await tester.enterText(_key('exam-text'), 'word');
      await tester.longPress(_key('exam-text'));
      await tester.pumpAndSettle();
      final state = tester.state<EditableTextState>(find.descendant(of: _key('exam-text'), matching: find.byType(EditableText)));
      final menu = ExamTextInput.menu(state.context, state) as AdaptiveTextSelectionToolbar;
      expect(
        menu.buttonItems!.map((b) => b.type).toSet().difference({
          ContextMenuButtonType.cut,
          ContextMenuButtonType.copy,
          ContextMenuButtonType.paste,
          ContextMenuButtonType.selectAll,
        }),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('every other field has it', (tester) async {
      await pumpApp(tester, const Material(child: UTextField(key: ValueKey('note'))));
      final f = field(tester, 'note');
      expect(f.autocorrect, isTrue);
      expect(f.enableSuggestions, isTrue);
      expect(f.enableIMEPersonalizedLearning, isTrue);
      expect(f.stylusHandwritingEnabled, isTrue);
    });
  });

  group('the screen stays on', () {
    late List<Object?> calls;
    setUp(() {
      calls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.cycleuni.unicou/projector'),
        (c) async {
          calls.add(c.arguments);
          return null;
        },
      );
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.cycleuni.unicou/projector'),
        null,
      ),
    );

    testWidgets('while a question is open, for the student', (tester) async {
      final api = await signedInApi(
        activityRoutes(role: 'student'),
        me: meJson(id: 's1', role: 'student'),
      );
      await bootApp(tester, api, location: '/courses/c1/live', settle: false);
      await connectLive(tester, api, activities: []);
      expect(calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('until the last one who needs it lets go', (tester) async {
      await tester.pumpWidget(const KeepAwakeWhile(on: true, child: SizedBox()));
      final projector = Object();
      await KeepAwake.instance.hold(projector);
      await KeepAwake.instance.release(projector);
      expect(calls, [true]);
      await tester.pumpWidget(const KeepAwakeWhile(on: false, child: SizedBox()));
      expect(calls, [true, false]);
      await tester.pumpWidget(const TickerMode(enabled: false, child: KeepAwakeWhile(on: true, child: SizedBox())));
      expect(calls, [true, false], reason: 'a page that is not shown');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('for an open question and an exam paper', (tester) async {
      await openLive(tester, await studentApi(const {}), [liveExam()]);
      await tester.pumpAndSettle();
      expect(calls, [true]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(calls, [true, false]);
    });
  });

  testWidgets('Ctrl and a digit go to a destination, not from under a dialog', (tester) async {
    final went = <int>[];
    await pumpApp(
      tester,
      Builder(
        builder: (context) => AdaptiveScaffold(
          destinations: [for (var i = 0; i < 3; i++) AdaptiveDestination(icon: AppIcons.bell, selectedIcon: AppIcons.bell, label: 'd$i')],
          selectedIndex: 0,
          onDestinationSelected: went.add,
          body: UButton(
            key: const ValueKey('open'),
            onPressed: () => showUDialog<void>(
              context: context,
              builder: (_) => const UDialog(title: Text('t')),
            ),
            label: const Text('open'),
          ),
        ),
      ),
      size: foldOpen,
    );
    Future<void> press(LogicalKeyboardKey digit) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(digit);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }

    await press(LogicalKeyboardKey.digit2);
    await press(LogicalKeyboardKey.digit7);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    expect(went, [1]);
    await tester.tap(_key('open'));
    await tester.pumpAndSettle();
    await press(LogicalKeyboardKey.digit3);
    expect(went, [1]);
  });

  testWidgets('an iPhone tells where it folds; a region of another window size is ignored', (tester) async {
    late MockStreamHandlerEventSink sink;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel(IosFold.channelName),
      MockStreamHandler.inline(
        onListen: (_, events) {
          sink = events;
        },
      ),
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockStreamHandler(const EventChannel(IosFold.channelName), null));
    var seen = <Rect>[];
    await pumpApp(
      tester,
      IosFold(
        child: Builder(
          builder: (context) {
            seen = [for (final f in MediaQuery.displayFeaturesOf(context)) f.bounds];
            return const SizedBox();
          },
        ),
      ),
      size: const Size(900, 640),
    );
    expect(seen, isEmpty);
    sink.success([900.0, 640.0, 440.0, 0.0, 460.0, 640.0]);
    await pumpFrames(tester);
    expect(seen, [const Rect.fromLTRB(440, 0, 460, 640)]);
    tester.view.physicalSize = const Size(440, 640) * tester.view.devicePixelRatio;
    await pumpFrames(tester);
    expect(seen, isEmpty);
    sink.success([440.0, 640.0]);
    await pumpFrames(tester);
    expect(seen, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('the course tab stays through a fold', (tester) async {
    final api = await signedInApi(activityRoutes());
    await bootApp(tester, api, location: '/courses/c1/activities', settle: false, size: foldClosed);
    await connectLive(tester, api, activities: []);
    final GoRouter router = ProviderScope.containerOf(tester.element(find.byType(UniCouApp))).read(routerProvider);
    await fold(tester, (at) => expect(router.routerDelegate.currentConfiguration.uri.path, '/courses/c1/activities', reason: at));
    await tester.pumpWidget(const SizedBox());
  });
}
