import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/exam/exam_focus.dart';
import 'package:unicou_app/features/exam/monitor_signals.dart';

const _ms = Duration(milliseconds: 1);

void main() {
  /// What the page answers when it is asked whether it has the focus.
  late bool focused;

  setUp(() => focused = true);

  ExamFocusControl control({bool windowed = true, bool listen = false}) {
    final c = ExamFocusControl(windowed: windowed, focused: () => focused, browser: true, listen: listen)..asked = true;
    addTearDown(c.dispose);
    return c;
  }

  /// Another window is in use, long enough to cover.
  Future<ExamFocusControl> away(WidgetTester tester) async {
    final c = control()..onLifecycle(AppLifecycleState.inactive);
    await tester.pump(examBlurDelay);
    expect(c.covered, isTrue);
    return c;
  }

  testWidgets('a loss shorter than the delay never covers, one that lasts it does', (tester) async {
    final c = control();
    var told = 0;
    c.addListener(() => told++);
    c.onLifecycle(AppLifecycleState.inactive);
    await tester.pump(examBlurDelay - _ms);
    c.onLifecycle(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 5));
    expect((c.covered, told), (false, 0));

    c.onLifecycle(AppLifecycleState.inactive);
    await tester.pump(examBlurDelay - _ms);
    expect(c.covered, isFalse);
    await tester.pump(_ms);
    expect((c.covered, told), (true, 1));
  });

  testWidgets('hidden covers at once; back in view without the focus keeps it; the focus ends it after a moment', (tester) async {
    focused = false;
    final c = control()..onLifecycle(AppLifecycleState.hidden);
    expect(c.covered, isTrue);
    // The binding goes through `inactive` on the way back.
    c
      ..onLifecycle(AppLifecycleState.inactive)
      ..onLifecycle(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 5));
    expect(c.covered, isTrue);
    c.onFocus();
    await tester.pump(examBlurSettle - _ms);
    expect(c.covered, isTrue);
    await tester.pump(_ms);
    expect(c.covered, isFalse);
  });

  testWidgets('the focus lost again before the moment is over: still covered', (tester) async {
    final c = await away(tester);
    c.onFocus();
    await tester.pump(examBlurSettle - _ms);
    c.onLifecycle(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 5));
    expect(c.covered, isTrue);
  });

  testWidgets('a pointer that is down keeps it until it is up', (tester) async {
    focused = false;
    final c = await away(tester);
    c
      ..hold(1)
      ..onFocus();
    await tester.pump(const Duration(seconds: 1));
    expect(c.covered, isTrue);
    c.release(1);
    expect(c.covered, isFalse);

    // Up again before the moment is over: that still counts.
    c.onLifecycle(AppLifecycleState.hidden);
    c
      ..onFocus()
      ..hold(2)
      ..release(2);
    expect(c.covered, isTrue);
    await tester.pump(examBlurSettle);
    expect(c.covered, isFalse);
  });

  testWidgets('a press that never comes up does not keep it: a new one takes its place', (tester) async {
    final c = await away(tester);
    c
      ..onFocus()
      ..hold(1);
    await tester.pump(const Duration(seconds: 1));
    expect(c.covered, isTrue);
    c
      ..hold(2)
      ..release(2);
    await tester.pump(examBlurSettle);
    expect(c.covered, isFalse);
  });

  testWidgets('a press holds it no longer than its limit, counted from when the focus came back', (tester) async {
    final c = await away(tester);
    c.hold(1);
    await tester.pump(examBlurHold - _ms);
    expect(c.covered, isTrue, reason: 'a long press');
    // Told again, by another press or by the browser: the limit does not start anew.
    c.onFocus();
    await tester.pump(_ms);
    expect(c.covered, isFalse);
    c.release(1);

    // Nothing of it is left for the next time.
    c.onLifecycle(AppLifecycleState.hidden);
    c.onFocus();
    await tester.pump(examBlurSettle - _ms);
    expect(c.covered, isTrue);
    await tester.pump(_ms);
    expect(c.covered, isFalse);
    c
      ..onLifecycle(AppLifecycleState.hidden)
      ..hold(2);
    await tester.pump(examBlurHold - _ms);
    expect(c.covered, isTrue);
    c.release(2);
    expect(c.covered, isFalse);
  });

  testWidgets('a press on a page that has the focus uncovers, also when nobody told of it', (tester) async {
    focused = false;
    final c = await away(tester);
    c
      ..hold(1)
      ..release(1);
    await tester.pump(const Duration(seconds: 1));
    expect(c.covered, isTrue, reason: 'the focus is elsewhere');
    focused = true;
    c
      ..hold(2)
      ..release(2);
    await tester.pump(examBlurSettle);
    expect(c.covered, isFalse);
  });

  testWidgets('never when it is not asked for, nor on a phone; asked no more while covered: the paper is back', (tester) async {
    for (final c in [control()..asked = false, control(windowed: false)]) {
      c.onLifecycle(AppLifecycleState.inactive);
      await tester.pump(const Duration(seconds: 5));
      c.onLifecycle(AppLifecycleState.hidden);
      expect(c.covered, isFalse);
    }
    final c = await away(tester);
    c.asked = false;
    expect(c.covered, isFalse);
  });

  testWidgets('UniCou’s own picker is excused, but no longer than its allowance', (tester) async {
    final c = control();
    final picking = Completer<void>();
    unawaited(whileOwnPicker(() => picking.future));
    c.onLifecycle(AppLifecycleState.inactive);
    await tester.pump(ownPickerAllowance - _ms);
    expect(c.covered, isFalse);
    await tester.pump(_ms);
    await tester.pump(examBlurDelay);
    expect(c.covered, isTrue);
    picking.complete();
    await tester.pump();
  });

  testWidgets('a picker that closes before the focus is back flashes no cover', (tester) async {
    final c = control();
    var seen = false;
    c.addListener(() => seen = seen || c.covered);
    for (final gone in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      final picking = Completer<void>();
      unawaited(whileOwnPicker(() => picking.future));
      c.onLifecycle(gone);
      await tester.pump(const Duration(seconds: 20));
      picking.complete();
      await tester.pump(examBlurDelay - _ms);
      c.onLifecycle(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 5));
    }
    expect(seen, isFalse);
  });

  testWidgets('a paper opened in a window that is not in use is covered; it hears of the window by itself', (tester) async {
    focused = false;
    final c = control(listen: true);
    await tester.pump(examBlurDelay);
    expect(c.covered, isTrue);
    focused = true;
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(examBlurSettle);
    expect(c.covered, isFalse);
  });
}
