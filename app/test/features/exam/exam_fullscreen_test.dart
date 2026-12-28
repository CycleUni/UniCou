import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/exam/exam_fullscreen.dart';
import 'package:unicou_app/features/exam/exam_room.dart';
import 'package:unicou_app/features/exam/monitor_signals.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';

class FakeExamBrowser implements ExamBrowser {
  FakeExamBrowser({this.supported = true, bool full = false}) : full = ValueNotifier(full);

  @override
  final bool supported;
  @override
  final ValueNotifier<bool> full;

  /// What the next request answers; null: nothing at all.
  bool? grants = true;
  int asked = 0;

  @override
  Future<bool> enter() {
    asked++;
    final g = grants;
    if (g == null) return Completer<bool>().future;
    if (g) full.value = true;
    return Future.value(g);
  }
}

void main() {
  late FakeExamBrowser browser;

  ExamFullscreenControl control({bool supported = true, bool full = false, bool native = false}) {
    browser = FakeExamBrowser(supported: supported, full: full);
    final c = ExamFullscreenControl(native ? null : browser)..asked = true;
    addTearDown(c.dispose);
    return c;
  }

  group('when the paper is covered', () {
    test('as long as the exam asks for full screen and the page is not in it', () async {
      final c = control();
      expect((c.covered, c.outside), (true, true));
      await c.enter();
      expect((c.covered, c.outside), (false, false));
      browser.full.value = false; // Esc
      expect((c.covered, c.outside), (true, true));
    });

    test('not when it is not asked for: the review of a handed-in paper, an exam-only session', () {
      final c = control()..asked = false;
      expect((c.covered, c.outside, c.unsupported), (false, false, false));
    });

    test('not in the native Apps', () {
      final c = control(native: true);
      expect((c.covered, c.outside, c.unsupported), (false, false, false));
    });

    test('not in a browser without full screen, which is noted', () {
      final c = control(supported: false);
      expect((c.covered, c.outside, c.unsupported), (false, false, true));
    });

    testWidgets('refused twice: the paper opens and the time still counts; full screen later starts it anew', (tester) async {
      final c = control();
      browser.grants = false;
      await c.enter();
      expect((c.covered, c.refused), (true, false));
      browser.grants = null; // a browser that never answers
      unawaited(c.enter());
      expect(c.entering, isTrue);
      await tester.pump(const Duration(seconds: 5));
      expect((c.covered, c.refused, c.outside, c.entering), (false, true, true, false));
      browser.full.value = true;
      browser.full.value = false;
      expect((c.covered, c.refused), (true, false));
    });

    testWidgets('a picture picker is no exit; the cover comes when it closes', (tester) async {
      final c = control(full: true);
      var told = 0;
      c.addListener(() => told++);
      final picking = Completer<void>();
      unawaited(whileOwnPicker(() => picking.future));
      browser.full.value = false;
      expect((c.covered, c.outside), (false, false));
      final before = told;
      picking.complete();
      await tester.pump();
      expect((c.covered, c.outside), (true, true));
      expect(told, greaterThan(before));
    });

    testWidgets('a picker that never closes excuses no more than its allowance', (tester) async {
      final c = control();
      final picking = Completer<void>();
      unawaited(whileOwnPicker(() => picking.future));
      expect(c.covered, isFalse);
      await tester.pump(ownPickerAllowance + const Duration(seconds: 1));
      expect(c.covered, isTrue);
      picking.complete();
      await tester.pump();
    });
  });

  group('the cover', () {
    late TextEditingController answer;
    late FocusNode field;
    late int over;

    setUp(() {
      answer = TextEditingController();
      field = FocusNode();
      over = 0;
    });

    Future<void> open(WidgetTester tester, ExamFullscreenControl c, {Duration left = const Duration(minutes: 10)}) async {
      final endsAt = DateTime.now().add(left).millisecondsSinceEpoch;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('zh', 'TW'),
          localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (context, _) => ExamRoom(
                active: true,
                title: '期中考',
                who: '學生甲',
                time: ExamTime(endsAt: endsAt, offsetMs: 0, onDone: () => over++),
                questions: c.covered ? null : const [(answered: false, marked: false, onPage: true)],
                child: ExamFullscreenCover(
                  control: c,
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        const Text('SECRET question'),
                        TextField(controller: answer, focusNode: field),
                        Builder(
                          builder: (context) => TextButton(
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (context) => AlertDialog(
                                content: const Text('SECRET picture'),
                                actions: [
                                  TextButton(
                                    onPressed: () => showDialog<void>(context: context, builder: (_) => const Text('SECRET menu')),
                                    child: const Text('more'),
                                  ),
                                ],
                              ),
                            ),
                            child: const Text('enlarge'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('hides the questions from eyes, screen readers and keyboard, and keeps what was typed', (tester) async {
      final semantics = tester.ensureSemantics();
      final c = control(full: true);
      await open(tester, c);
      await tester.enterText(find.byType(TextField), 'my answer');
      await tester.pump();
      expect(field.hasFocus, isTrue);
      expect(find.semantics.byValue('my answer'), findsOne);
      expect(find.semantics.byLabel(RegExp('SECRET')), findsOne);

      browser.full.value = false;
      await tester.pump();
      await tester.pump();
      expect(find.text('SECRET question').hitTestable(), findsNothing);
      expect(find.text('SECRET question'), findsNothing, reason: 'offstage');
      expect(find.semantics.byLabel(RegExp('SECRET')), findsNothing);
      expect(find.semantics.byValue('my answer'), findsNothing);
      expect(field.hasFocus, isFalse);
      // The keyboard goes round without it.
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(field.hasFocus, isFalse);
      }
      // What stays: the time, the reason and the way in.
      expect(find.byKey(const ValueKey('exam-time')), findsOneWidget);
      expect(find.text('本次考試須以全螢幕作答，進入全螢幕後才會顯示題目'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('exam-fullscreen-enter')));
      await tester.pump();
      await tester.pump();
      expect(browser.asked, 1);
      expect(find.text('SECRET question'), findsOneWidget);
      expect(find.text('my answer'), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-fullscreen-cover')), findsNothing);
      expect(field.hasFocus, isTrue, reason: 'back where the student was');
      semantics.dispose();
    });

    testWidgets('closes every dialog above the paper', (tester) async {
      final c = control(full: true);
      await open(tester, c);
      await tester.tap(find.text('enlarge'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('more'));
      await tester.pumpAndSettle();
      expect(find.text('SECRET menu'), findsOneWidget);
      browser.full.value = false;
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('SECRET', skipOffstage: false), findsOneWidget, reason: 'the paper itself, offstage');
      expect(find.byKey(const ValueKey('exam-fullscreen-enter')).hitTestable(), findsOneWidget);
    });

    testWidgets('the button waits for the browser', (tester) async {
      final c = control();
      browser.grants = null;
      await open(tester, c);
      await tester.tap(find.byKey(const ValueKey('exam-fullscreen-enter')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('exam-fullscreen-enter')), warnIfMissed: false);
      await tester.pump();
      expect(browser.asked, 1);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('time runs out while covered: the paper is told', (tester) async {
      final c = control();
      await open(tester, c, left: const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('exam-fullscreen-cover')), findsOneWidget);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(seconds: 2));
      expect(over, 1);
    });

    testWidgets('refused twice: the paper with a line that says so and one more way in', (tester) async {
      final c = control();
      browser.grants = false;
      await open(tester, c);
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('exam-fullscreen-enter')));
        await tester.pump();
      }
      await tester.pump();
      expect(find.text('SECRET question'), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-fullscreen-refused')), findsOneWidget);
      browser.grants = true;
      await tester.tap(find.byKey(const ValueKey('exam-fullscreen-enter')));
      await tester.pump();
      expect(find.byKey(const ValueKey('exam-fullscreen-refused')), findsNothing);
      expect(find.text('SECRET question'), findsOneWidget);
    });
  });
}
