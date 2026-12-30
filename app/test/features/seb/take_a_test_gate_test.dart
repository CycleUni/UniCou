import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/network/take_a_test.dart';
import 'package:unicou_app/features/seb/seb_gate.dart';
import 'package:unicou_app/features/seb/seb_repository.dart';

import '../../helpers/pump.dart';

/// One Take a Test window and the server behind it: [locked] is what Take a Test says, [accepts] whether the server
/// believes it, [locks] what `lockDown` does.
class _Window implements SebRepository {
  bool? locked = false;
  bool accepts = true;
  bool locks = false;
  bool seb = false;
  String reason = 'tat.insecure';
  int statuses = 0;
  int asked = 0;

  @override
  Future<SebStatus> status(String aid) async {
    statuses++;
    final ok = accepts && locked == true;
    return SebStatus(
      mode: SebMode.required,
      required: true,
      exempt: false,
      satisfied: ok,
      sebAvailable: seb,
      tatAvailable: true,
      reason: ok ? null : reason,
    );
  }

  Future<bool?> secure() async {
    asked++;
    return locked;
  }

  Future<void> lockDown() async {
    if (locks) locked = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  Future<void> open(WidgetTester tester, _Window w, {bool inside = true, Size size = const Size(1000, 700)}) async {
    await pumpApp(
      tester,
      const SebGate(
        activityId: 'a1',
        child: Text('paper', key: ValueKey('paper')),
      ),
      size: size,
      settle: false,
      overrides: [
        sebRepositoryProvider.overrideWithValue(w),
        inTakeATestProvider.overrideWithValue(inside),
        takeATestSecureProvider.overrideWithValue(w.secure),
        requestTakeATestLockdownProvider.overrideWithValue(w.lockDown),
      ],
    );
    // The first screen of the file still fetches the deferred part, which takes a frame more.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// The page is gone: nothing may ask any more (a pending timer would fail the test as well).
  Future<void> close(WidgetTester tester, _Window w) async {
    await tester.pumpWidget(const SizedBox());
    final asked = w.asked;
    await tester.pump(const Duration(minutes: 1));
    expect(w.asked, asked);
  }

  testWidgets('waits first, then says that the PC is not locked, and opens the exam when it is', (tester) async {
    final w = _Window();
    await open(tester, w);
    expect(_key('tat-waiting'), findsOneWidget);
    expect(_key('tat-insecure'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    expect(_key('tat-insecure'), findsOneWidget);
    expect(_key('tat-open'), findsNothing);
    expect(find.text('Take a Test 沒有鎖定這台電腦'), findsOneWidget);
    expect(w.statuses, 1);
    w.locked = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(_key('paper'), findsOneWidget);
    expect(w.statuses, 2);
    // No more questions once the exam shows.
    final asked = w.asked;
    await tester.pump(const Duration(minutes: 1));
    expect(w.asked, asked);
    await close(tester, w);
  });

  testWidgets('a lock that comes a moment after the page: only the wait is seen', (tester) async {
    final w = _Window()..locked = null;
    await open(tester, w);
    await tester.pump(const Duration(seconds: 2));
    expect(_key('tat-waiting'), findsOneWidget);
    w.locked = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(_key('paper'), findsOneWidget);
    await close(tester, w);
  });

  testWidgets('trying again: a failure is said in place, a success opens the exam', (tester) async {
    final w = _Window();
    await open(tester, w);
    await tester.pump(const Duration(seconds: 6));
    expect(_key('tat-lock-failed'), findsNothing);
    await tester.tap(_key('tat-lock-retry'));
    await tester.pump();
    await tester.pump();
    // `lockDown` came back without an error, but the PC is not locked: only what the PC is counts.
    expect(tester.widget<Text>(_key('tat-lock-failed')).data, '仍然無法鎖定這台電腦。');
    expect(w.statuses, 1);
    w.locks = true;
    await tester.tap(_key('tat-lock-retry'));
    await tester.pump();
    await tester.pump();
    expect(_key('paper'), findsOneWidget);
    await close(tester, w);
  });

  testWidgets('locked, but the server refuses: it is asked again only now and then, and by the button, which says that the PC is locked', (
    tester,
  ) async {
    final w = _Window()
      ..locked = true
      ..accepts = false;
    await open(tester, w);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    expect(_key('tat-insecure'), findsOneWidget);
    expect(w.statuses, 2);
    await tester.pump(const Duration(seconds: 2));
    expect(w.statuses, 3);
    await tester.tap(_key('tat-lock-retry'));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<Text>(_key('tat-lock-failed')).data, startsWith('Take a Test 回報電腦已鎖定'));
    w.accepts = true;
    await tester.tap(_key('tat-lock-retry'));
    await tester.pump();
    await tester.pump();
    expect(_key('paper'), findsOneWidget);
    await close(tester, w);
  });

  testWidgets('Safe Exam Browser is named only where the exam offers it, whatever reason the server names first', (tester) async {
    for (final seb in [false, true]) {
      final w = _Window()
        ..seb = seb
        ..reason = seb ? 'seb.required' : 'tat.insecure';
      await open(tester, w);
      await tester.pump(const Duration(seconds: 6));
      expect(_key('tat-insecure'), findsOneWidget);
      expect(find.textContaining('Safe Exam Browser'), seb ? findsOneWidget : findsNothing);
      await close(tester, w);
    }
  });

  testWidgets('a small window: everything can be reached, the part for IT staff opens', (tester) async {
    final w = _Window();
    await open(tester, w, size: const Size(500, 400));
    await tester.pump(const Duration(seconds: 6));
    expect(find.textContaining('Remove Lock Computer'), findsNothing);
    await tester.ensureVisible(find.text('給資訊人員'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('給資訊人員'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final log = find.textContaining('Management-SecureAssessment');
    await tester.ensureVisible(log);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getRect(log).bottom, lessThanOrEqualTo(400));
    expect(find.textContaining('Remove Lock Computer'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester, w);
  });

  testWidgets('an ordinary browser, and the wrong network, keep the ordinary screen and ask nothing', (tester) async {
    for (final (inside, reason) in [(false, 'tat.required'), (true, 'seb.network')]) {
      final w = _Window()..reason = reason;
      await open(tester, w, inside: inside);
      await tester.pump(const Duration(seconds: 10));
      expect(_key('seb-required'), findsOneWidget, reason: reason);
      expect(w.asked, 0, reason: reason);
      await close(tester, w);
    }
  });
}
