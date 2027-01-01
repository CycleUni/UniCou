import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/features/exam/exam_item_activity.dart';
import 'package:unicou_app/features/exam/exam_monitor.dart';
import 'package:unicou_app/features/exam/monitor_signals.dart';

/// What the reporter sends by the exam integrity spec: beats, lengths, time outside full screen, a paste of the paper's own
/// text, and what happens after the hand-in.
bool _always() => true;

/// The clock that is never set stands still: lengths come from `now` alone, however slow the machine.
int _still() => 0;
Future<bool> _noTab(String _) async => false;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int now;
  late List<Map<String, Object?>> sent;
  Object? Function(Map<String, Object?> body)? refuse;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = 1000000;
    sent = [];
    refuse = null;
  });

  ExamMonitorReporter reporter({
    int Function() elapsed = _still,
    bool Function() focused = _always,
    Future<bool> Function(String tab) tabOpen = _noTab,
    void Function(String code)? onRefused,
    String userId = 's1',
  }) => ExamMonitorReporter(
    activityId: 'q1',
    userId: userId,
    runNo: 1,
    elapsed: elapsed,
    focused: focused,
    tabOpen: tabOpen,
    onRefused: onRefused,
    deviceId: 'dev-a',
    device: (client: 'web', os: 'windows', browser: 'chrome'),
    clock: () => now,
    listen: false,
    send: (body) async {
      final e = refuse?.call(body);
      if (e != null) throw e;
      sent.add(jsonDecode(jsonEncode(body)) as Map<String, Object?>);
    },
  );

  List<Map<String, Object?>> events([String? kind]) => [
    for (final b in sent)
      for (final e in (b['events']! as List<Object?>).cast<Map<String, Object?>>())
        if (kind == null || e['kind'] == kind) e,
  ];

  /// Device clock and timers go on together.
  void pass(FakeAsync async, Duration d) {
    const step = Duration(seconds: 1);
    for (var left = d; left > Duration.zero; left -= step) {
      now += step.inMilliseconds;
      async.elapse(step);
    }
  }

  void run(void Function(FakeAsync async, ExamMonitorReporter m) body, {bool started = true}) => fakeAsync((async) {
    final m = reporter();
    if (started) {
      unawaited(m.start());
      async.flushMicrotasks();
    }
    body(async, m);
    m.cancel();
    async.flushMicrotasks();
  });

  group('beats', () {
    test('with the first report and then every minute, also when nothing happens; none after the end', () {
      run((async, m) {
        expect(events().map((e) => e['kind']), ['open', 'beat']);
        pass(async, const Duration(minutes: 3));
        expect(events('beat'), hasLength(4));
        final last = events('beat').last;
        expect(last.keys, unorderedEquals(['id', 'kind', 'at']));
        expect(events('beat').map((e) => e['id']).toSet(), hasLength(4));
        m.stop();
        pass(async, const Duration(minutes: 3));
        expect(events('beat'), hasLength(4));
      });
    });

    test('those missed without a connection are not made up: one goes when it is back', () {
      run((async, m) {
        refuse = (_) => const AppError.network();
        pass(async, const Duration(minutes: 10));
        expect(m.pending, isEmpty);
        refuse = null;
        m.onOnline();
        async.flushMicrotasks();
        expect(events('beat'), hasLength(2));
      });
    });

    test('go along with a draft that is sent then, and by themselves when the server did not take them or there is none', () {
      run((async, m) {
        bool? taken;
        m.offerBeat = () {
          if (taken case final t? when m.takeBeat()) Timer(const Duration(seconds: 2), () => m.beatDone(taken: t));
        };
        expect(m.takeBeat(), isFalse, reason: 'none is due');
        pass(async, const Duration(minutes: 1));
        expect(events('beat'), hasLength(2));
        taken = true;
        pass(async, const Duration(minutes: 2, seconds: 5));
        expect(events('beat'), hasLength(2));
        taken = false;
        pass(async, const Duration(minutes: 1));
        expect(events('beat'), hasLength(3));
      });
    });

    test('while one is on its way with a draft, events go without a second one', () {
      run((async, m) {
        m.offerBeat = m.takeBeat;
        pass(async, const Duration(minutes: 1));
        m.fullscreenUnsupported();
        async.flushMicrotasks();
        expect(events().map((e) => e['kind']), ['open', 'beat', 'no_fullscreen']);
        m.beatDone(taken: true);
        async.flushMicrotasks();
        expect(events('beat'), hasLength(1));
      });
    });

    test('with something to report they go with that, not with the draft', () {
      run((async, m) {
        refuse = (_) => const AppError.network();
        m.fullscreenUnsupported();
        async.flushMicrotasks();
        final taken = <bool>[];
        m.offerBeat = () => taken.add(m.takeBeat());
        pass(async, const Duration(minutes: 2));
        expect(taken, [false, false]);
      });
    });
  });

  group('refusals', () {
    for (final code in ['exam.errMonitorOff', 'exam.errMonitorClosed', 'exam.errStaleRun', 'exam.errMonitorSubmitted', 'exam.errNotExam']) {
      test('$code is final', () {
        run((async, m) {
          var calls = 0;
          refuse = (_) {
            calls++;
            return AppError(code: code, status: 409);
          };
          pass(async, const Duration(minutes: 5));
          expect(calls, 1);
          refuse = null;
          pass(async, const Duration(minutes: 5));
          expect(events('beat'), hasLength(1));
        });
      });
    }

    for (final e in const [
      AppError(code: 'common.errNotFound', status: 404),
      AppError(code: 'common.errForbidden', status: 403),
      AppError(code: 'auth.errSessionExpired', status: 401),
      AppError(code: 'common.errConflict', status: 409),
      AppError(code: 'common.errRateLimited', status: 429),
      AppError(code: 'common.errInternal', status: 500),
    ]) {
      test('${e.code} (${e.status}) is tried again and nothing is lost', () {
        run((async, m) {
          refuse = (_) => e;
          m.onLifecycle(AppLifecycleState.hidden);
          now += 9000;
          m.onLifecycle(AppLifecycleState.resumed);
          pass(async, const Duration(minutes: 5));
          refuse = null;
          pass(async, const Duration(minutes: 2));
          expect(events('leave'), hasLength(1));
          expect(events('beat').length, greaterThan(1));
        });
      });
    }

    test('one event the server does not take (400) does not hold up the others', () {
      run((async, m) {
        refuse = (b) => (b['events']! as List<Object?>).any((e) => (e! as Map)['kind'] == 'no_fullscreen')
            ? const AppError(code: 'common.errValidation', status: 400)
            : null;
        m.outsideFullscreen(true);
        pass(async, const Duration(seconds: 20));
        m.outsideFullscreen(false);
        m.onSignal(MonitorSignal.copy);
        pass(async, const Duration(minutes: 7));
        expect(events('clipboard'), hasLength(1));
        expect(m.pending, isEmpty);
        expect(events('beat').length, greaterThan(5));
      });
    });

    test('an older server that knows no beats still gets the rest', () {
      refuse = (b) => (b['events']! as List<Object?>).any((e) => (e! as Map)['kind'] == 'beat')
          ? const AppError(code: 'common.errValidation', status: 400)
          : null;
      run((async, m) {
        pass(async, const Duration(minutes: 3));
        m.onLifecycle(AppLifecycleState.hidden);
        now += 9000;
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(events().map((e) => e['kind']), ['open', 'away', 'leave']);
      });
    });
  });

  group('lengths', () {
    test('blurs are one event with their total length; other signals have none', () {
      run((async, m) {
        for (final ms in [2000, 3500]) {
          m.onLifecycle(AppLifecycleState.inactive);
          now += ms;
          m.onLifecycle(AppLifecycleState.resumed);
          now += 1000;
        }
        m.onSignal(MonitorSignal.copy);
        m.stop();
        async.flushMicrotasks();
        expect(events('blur').single, allOf(containsPair('count', 2), containsPair('duration_ms', 5500)));
        expect(events('clipboard').single.keys, isNot(contains('duration_ms')));
      });
    });

    test('the length of a blur is kept over a reload', () {
      run((async, m) {
        m.onLifecycle(AppLifecycleState.inactive);
        now += 4000;
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        final again = reporter();
        unawaited(again.start());
        async.flushMicrotasks();
        expect(events('blur').single, containsPair('duration_ms', 4000));
        again.cancel();
      });
    });

    test('a leave names the moment its away did', () {
      run((async, m) {
        m.onLifecycle(AppLifecycleState.inactive);
        now += 700;
        m.onLifecycle(AppLifecycleState.hidden);
        now += 9000;
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(events('leave').single['left_at'], events('away').single['at']);
      });
    });
  });

  group('full screen', () {
    test('time outside is recorded with its length, five seconds or less are not', () {
      run((async, m) {
        m.outsideFullscreen(true);
        now += 5000;
        m.outsideFullscreen(false);
        final at = now;
        m.outsideFullscreen(true);
        m.outsideFullscreen(true); // said again: still the same time
        now += 8000;
        m.outsideFullscreen(false);
        m.stop();
        async.flushMicrotasks();
        final e = events('no_fullscreen').single;
        expect(e, allOf(containsPair('duration_ms', 8000), containsPair('count', 1), containsPair('at', at)));
        expect(e.keys, isNot(contains('action')));
      });
    });

    test('a paper that stays outside is told every five minutes, and the whole time adds up', () {
      run((async, m) {
        m.outsideFullscreen(true);
        pass(async, const Duration(minutes: 7));
        expect(events('no_fullscreen'), isNotEmpty);
        m.stop();
        async.flushMicrotasks();
        final total = events('no_fullscreen').fold<int>(0, (n, e) => n + (e['duration_ms']! as int));
        expect(total, const Duration(minutes: 7).inMilliseconds);
      });
    });

    test('away from the page is a leave, not time outside full screen', () {
      run((async, m) {
        m.outsideFullscreen(true);
        now += 10000;
        m.onLifecycle(AppLifecycleState.hidden);
        now += 60000;
        m.onLifecycle(AppLifecycleState.resumed);
        now += 7000;
        m.stop();
        async.flushMicrotasks();
        expect(events('no_fullscreen').single, allOf(containsPair('duration_ms', 17000), containsPair('count', 2)));
      });
    });

    test('a browser without full screen says so once', () {
      run((async, m) {
        m.fullscreenUnsupported();
        m.fullscreenUnsupported();
        m.stop();
        async.flushMicrotasks();
        final e = events('no_fullscreen').single;
        expect(e['action'], 'unsupported');
        expect(e.keys, isNot(contains('duration_ms')));
      });
    });

    test('noted before the start, it does not write over what an earlier page left behind', () {
      run((async, m) {
        // The last page was killed while the paper was left.
        unawaited(const ExamMonitorStore().save('q1', const MonitorBacklog(userId: 's1', runNo: 1, events: [], leftAt: 900000)));
        async.flushMicrotasks();
        sent.clear();
        final again = reporter()..fullscreenUnsupported();
        async.flushMicrotasks();
        unawaited(again.start());
        async.flushMicrotasks();
        expect(events('no_fullscreen'), hasLength(1));
        expect(events('leave').map((e) => e['left_at']), [900000]);
        again.cancel();
      });
    });

    test('and again under the same id after a reload, so the server keeps one', () {
      run((async, m) {
        m.fullscreenUnsupported();
        async.flushMicrotasks();
        m.cancel();
        final again = reporter();
        unawaited(again.start());
        async.flushMicrotasks();
        again.fullscreenUnsupported();
        async.flushMicrotasks();
        expect({for (final e in events('no_fullscreen')) e['id']}, hasLength(1));
        again.cancel();
      });
    });
  });

  group('a paste of the paper’s own text', () {
    test('what was copied here is known again, whatever the line ends; anything else is not', () {
      final c = PaperClipboard();
      expect(c.holds('x'), isFalse);
      c.copied('my first\r\nsentence ');
      c.copied('another');
      expect(c.holds('my first\nsentence'), isTrue);
      expect(c.holds('another'), isTrue);
      expect(c.holds('another one'), isFalse);
      c.copied('  ');
      expect(c.holds(''), isFalse, reason: 'a picture has no text');
    });

    test('is marked, counted apart, and its text is in nothing sent or stored', () {
      run((async, m) {
        PaperClipboard().copied('SECRET-ANSWER');
        m.onSignal(MonitorSignal.paste);
        m.onSignal(MonitorSignal.pasteInternal);
        m.onSignal(MonitorSignal.pasteInternal);
        async.flushMicrotasks();
        SharedPreferences.getInstance().then((p) {
          for (final k in p.getKeys()) {
            expect('${p.get(k)}', isNot(contains('SECRET')));
          }
        });
        m.stop();
        async.flushMicrotasks();
        final [outside, inside] = events('clipboard');
        expect(outside.keys, isNot(contains('internal')));
        expect(inside, allOf(containsPair('internal', true), containsPair('action', 'paste'), containsPair('count', 2)));
        expect(jsonEncode(sent), isNot(contains('SECRET')));
      });
    });
  });

  group('printing, dropped text and several screens', () {
    test('each goes with its kind, action and internal, and no length', () {
      run((async, m) {
        for (final s in [MonitorSignal.drop, MonitorSignal.dropInternal, MonitorSignal.print, MonitorSignal.multiScreen]) {
          m.onSignal(s);
        }
        m.stop();
        async.flushMicrotasks();
        const common = {'id', 'kind', 'at', 'count'};
        final [outside, inside] = events('clipboard');
        expect(outside.keys, unorderedEquals([...common, 'action']));
        expect(outside, containsPair('action', 'drop'));
        expect(inside.keys, unorderedEquals([...common, 'action', 'internal']));
        expect(inside, allOf(containsPair('action', 'drop'), containsPair('internal', true)));
        expect(events('print').single.keys, unorderedEquals(common));
        expect(events('multi_screen').single.keys, unorderedEquals(common));
      });
    });

    test('the printed line is one CSS string, whatever is in it', () {
      expect(cssString('考試 Exam'), '"考試 Exam"');
      expect(cssString('a"b\'c'), r'''"a\22 b'c"''');
      expect(cssString(r'a\b'), r'"a\5c b"');
      expect(cssString('a\r\nb\fc'), r'"a\d \a b\c c"');
      expect(cssString('</style><b>'), r'"\3c /style\3e \3c b\3e "');
    });
  });

  /// [body] with a started reporter of its own making.
  void withReporter(ExamMonitorReporter Function() make, void Function(FakeAsync async, ExamMonitorReporter m) body) => fakeAsync((async) {
    final m = make();
    unawaited(m.start());
    async.flushMicrotasks();
    body(async, m);
    m.cancel();
    async.flushMicrotasks();
  });

  test('every request names the run', () {
    run((async, m) {
      m.onLifecycle(AppLifecycleState.hidden);
      now += 6000;
      m.onLifecycle(AppLifecycleState.resumed);
      async.flushMicrotasks();
      expect(events('away'), hasLength(1));
      expect(sent.map((b) => b['run_no']), everyElement(1));
    });
  });

  group('UniCou’s own picker', () {
    test('within its allowance it is a neutral signal with its count and length', () {
      run((async, m) {
        for (final away in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
          final picking = Completer<void>();
          unawaited(whileOwnPicker(() => picking.future));
          m.onLifecycle(away);
          now += 20000;
          m.onLifecycle(AppLifecycleState.resumed);
          picking.complete();
          async.flushMicrotasks();
        }
        m.stop();
        async.flushMicrotasks();
        expect(events('picker').single, allOf(containsPair('count', 2), containsPair('duration_ms', 40000)));
        expect([...events('leave'), ...events('blur'), ...events('away')], isEmpty);
      });
    });

    test('one that was never said to be closed excuses nothing later', () {
      run((async, m) {
        final picking = Completer<void>();
        unawaited(whileOwnPicker(() => picking.future));
        pass(async, ownPickerAllowance + const Duration(seconds: 1));
        m.onLifecycle(AppLifecycleState.hidden);
        now += 30000;
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(events('away'), hasLength(1));
        expect(events('leave').single.keys, isNot(contains('picker')));
        picking.complete();
        async.flushMicrotasks();
      });
    });
  });

  group('back in view, but not in use', () {
    test('ends the leave and is a blur until the window has the focus', () {
      var focused = true;
      withReporter(() => reporter(focused: () => focused), (async, m) {
        m.onLifecycle(AppLifecycleState.hidden);
        now += 10000;
        focused = false;
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(events('leave').single['returned_at'], now);
        final back = now;
        now += 30000;
        focused = true;
        m.onFocus();
        m.stop();
        async.flushMicrotasks();
        expect(events('blur').single, allOf(containsPair('at', back), containsPair('duration_ms', 30000)));
      });
    });

    test('a focus that follows at once is no blur', () {
      var focused = true;
      withReporter(() => reporter(focused: () => focused), (async, m) {
        m.onLifecycle(AppLifecycleState.hidden);
        now += 10000;
        focused = false;
        m.onLifecycle(AppLifecycleState.resumed);
        now += 200;
        m.onFocus();
        m.stop();
        async.flushMicrotasks();
        expect(events('blur'), isEmpty);
      });
    });
  });

  test('hidden long after it blurred: a blur, and a leave from when it was hidden', () {
    run((async, m) {
      final blurred = now;
      m.onLifecycle(AppLifecycleState.inactive);
      now += 600000;
      final hidden = now;
      m.onLifecycle(AppLifecycleState.hidden);
      now += 1000;
      m.onLifecycle(AppLifecycleState.resumed);
      m.stop();
      async.flushMicrotasks();
      expect(events('leave').single, allOf(containsPair('left_at', hidden), containsPair('returned_at', hidden + 1000)));
      expect(events('blur').single, allOf(containsPair('at', blurred), containsPair('duration_ms', 600000)));
    });
  });

  group('a clock set back', () {
    test('does not shorten a leave, a blur or the time outside full screen', () {
      var mono = 0;
      withReporter(() => reporter(elapsed: () => mono), (async, m) {
        void tenMinutes() {
          mono += 600000;
          now -= 3600000;
        }

        final left = now;
        m.onLifecycle(AppLifecycleState.hidden);
        tenMinutes();
        m.onLifecycle(AppLifecycleState.resumed);
        m.onLifecycle(AppLifecycleState.inactive);
        tenMinutes();
        m.onLifecycle(AppLifecycleState.resumed);
        m.outsideFullscreen(true);
        tenMinutes();
        m.outsideFullscreen(false);
        m.stop();
        async.flushMicrotasks();
        expect(events('leave').single, allOf(containsPair('left_at', left), containsPair('returned_at', left + 600000)));
        expect(events('blur').single, containsPair('duration_ms', 600000));
        expect(events('no_fullscreen').single, containsPair('duration_ms', 600000));
      });
    });
  });

  group('two tabs of one browser', () {
    test('a leave of a tab that is still open is left to it, and so is what it has stored', () {
      fakeAsync((async) {
        final asked = <String>[];
        final first = reporter();
        unawaited(first.start());
        async.flushMicrotasks();
        first.onLifecycle(AppLifecycleState.hidden);
        async.flushMicrotasks();
        now += 60000;
        final second = reporter(
          tabOpen: (tab) async {
            asked.add(tab);
            return true;
          },
        );
        unawaited(second.start());
        async.flushMicrotasks();
        expect(asked, [first.tab]);
        expect(events('leave'), isEmpty);
        second.onSignal(MonitorSignal.copy);
        second.stop();
        async.flushMicrotasks();
        MonitorBacklog? kept;
        unawaited(const ExamMonitorStore().load('q1').then((b) => kept = b));
        async.flushMicrotasks();
        expect(kept?.leftAt, 1000000);
        now += 1000;
        first.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(events('leave').single['left_at'], 1000000);
        first.cancel();
      });
    });

    test('that of a closed tab is finished, with the same start', () {
      fakeAsync((async) {
        final first = reporter();
        unawaited(first.start());
        async.flushMicrotasks();
        first.onLifecycle(AppLifecycleState.hidden);
        async.flushMicrotasks();
        now += 60000;
        final second = reporter(tabOpen: (_) async => false);
        unawaited(second.start());
        async.flushMicrotasks();
        first.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(events('leave').map((e) => e['left_at']), [1000000, 1000000]);
        first.cancel();
        second.cancel();
      });
    });
  });

  group('time and changes per question', () {
    const five = Duration(minutes: 5);
    const refusedItems = AppError(code: 'common.errValidation', status: 400);
    bool holdsItems(Map<String, Object?> body) => (body['events']! as List<Object?>).any((e) => (e! as Map)['kind'] == 'items');

    /// Questions as told, with their time and changes.
    Map<String, (int, int)> told(Map<String, Object?> event) => {
      for (final i in (event['items']! as List<Object?>).cast<Map<String, Object?>>())
        i['item_id']! as String: (i['ms']! as int, i['changes']! as int),
    };

    List<Map<String, Object?>> one(int ms) => [
      {'item_id': 'i1', 'ms': ms, 'changes': 1},
    ];

    /// What is stored for user s1 in run 1.
    Map<String, dynamic>? kept(FakeAsync async, {String user = 's1', int run = 1}) {
      Map<String, dynamic>? got;
      unawaited(const ExamMonitorStore().loadItems('q1', user, run).then((k) => got = k?.items));
      async.flushMicrotasks();
      return got;
    }

    /// A reporter with its tracker, both on the clock [pass] moves.
    (ExamMonitorReporter, ExamItemActivity) tracked(FakeAsync async, {Future<bool> Function(String tab) tabOpen = _noTab}) {
      final a = ExamItemActivity(elapsed: () => now)..running = true;
      final m = reporter(tabOpen: tabOpen)..track(a);
      unawaited(m.start());
      async.flushMicrotasks();
      return (m, a);
    }

    test('every five minutes with the beat and at the end, the newest totals, once in a request', () {
      run((async, m) {
        var ms = 0;
        m.items = () => one(ms);
        pass(async, const Duration(minutes: 4, seconds: 59));
        ms = 7;
        expect(events('items'), isEmpty);
        pass(async, const Duration(seconds: 1));
        expect(events('items').single.keys, unorderedEquals(['id', 'kind', 'at', 'items']));
        expect(events('items').single['items'], one(7));
        expect((sent.last['events']! as List<Object?>).map((e) => (e! as Map)['kind']), ['beat', 'items']);
        ms = 8;
        pass(async, five);
        ms = 9;
        m.stop();
        async.flushMicrotasks();
        expect(events('items').map((e) => told(e)['i1']!.$1), [7, 8, 9]);
        expect(events('items').map((e) => e['id']).toSet(), hasLength(3));
        for (final b in sent) {
          expect((b['events']! as List<Object?>).where((e) => (e! as Map)['kind'] == 'items').length, lessThan(2));
        }
        pass(async, five);
        expect(events('items'), hasLength(3));
      });
    });

    test('none when nothing changed since the last one, or nothing is known', () {
      run((async, m) {
        var list = <Map<String, Object?>>[];
        m.items = () => list;
        pass(async, five);
        expect(events('items'), isEmpty);
        list = one(7);
        pass(async, five * 3);
        m.stop();
        async.flushMicrotasks();
        expect(events('items'), hasLength(1));
      });
    });

    test('a failure of what counts them reaches nobody', () {
      run((async, m) {
        m.items = () => throw StateError('broken');
        pass(async, five * 2);
        m.stop();
        async.flushMicrotasks();
        expect(events('beat'), hasLength(11));
      });
    });

    test('one that could not be sent goes with the next request, once and with the newest totals', () {
      run((async, m) {
        var ms = 7;
        m.items = () => one(ms);
        pass(async, const Duration(minutes: 4));
        refuse = (_) => const AppError.network();
        pass(async, const Duration(minutes: 7));
        expect(m.pending, isEmpty);
        ms = 12;
        refuse = null;
        m.onOnline();
        async.flushMicrotasks();
        expect(events('items').single['items'], one(12));
        // The same totals are not told again when the next five minutes are up.
        pass(async, const Duration(minutes: 4));
        expect(events('items'), hasLength(1));
      });
    });

    test('while one is due the draft does not take the beat: one request has both', () {
      run((async, m) {
        m.items = () => one(7);
        final taken = <bool>[];
        m.offerBeat = () {
          taken.add(m.takeBeat());
          if (taken.last) m.beatDone(taken: true);
        };
        pass(async, five);
        expect(taken, [true, true, true, true, false]);
        expect((sent.last['events']! as List<Object?>).map((e) => (e! as Map)['kind']), ['beat', 'items']);
      });
    });

    test('a full batch leaves room for the beat and the totals', () {
      run((async, m) {
        m.items = () => one(7);
        refuse = (_) => const AppError.network();
        for (var i = 0; i < 60; i++) {
          m.onLifecycle(AppLifecycleState.hidden);
          now += 9000;
          m.onLifecycle(AppLifecycleState.resumed);
        }
        pass(async, five);
        refuse = null;
        sent.clear();
        m.onOnline();
        async.flushMicrotasks();
        expect(sent.map((b) => (b['events']! as List<Object?>).length), [50, 12]);
        expect((events('leave').length, events('beat').length, events('items').length), (60, 1, 1));
      });
    });

    test('an older server refuses them: only they are dropped, and not sent again', () {
      run((async, m) {
        var ms = 0, refused = 0;
        m.items = () => one(++ms);
        refuse = (b) {
          if (!holdsItems(b)) return null;
          refused++;
          return refusedItems;
        };
        pass(async, five - const Duration(seconds: 1));
        m.onSignal(MonitorSignal.copy);
        pass(async, five * 3);
        m.onLifecycle(AppLifecycleState.hidden);
        now += 9000;
        m.onLifecycle(AppLifecycleState.resumed);
        m.stop();
        async.flushMicrotasks();
        expect(events('items'), isEmpty);
        expect(refused, 2, reason: 'with the beat, and alone');
        expect((events('beat').length, events('clipboard').length, events('leave').length), (20, 1, 1));
        expect(m.done, isTrue);
      });
    });

    test('another event at fault does not cost them', () {
      run((async, m) {
        m.items = () => one(7);
        refuse = (b) => (b['events']! as List<Object?>).any((e) => (e! as Map)['kind'] == 'clipboard') ? refusedItems : null;
        pass(async, const Duration(seconds: 1));
        m.onSignal(MonitorSignal.copy);
        pass(async, five * 2);
        expect(m.pending, isEmpty);
        expect((events('clipboard').length, events('items').length), (0, 1));
      });
    });

    test('the last one is tried again after the end, and only then is the reporter done', () {
      run((async, m) {
        m.items = () => one(7);
        refuse = (_) => const AppError.network();
        m.stop();
        async.flushMicrotasks();
        expect(m.done, isFalse);
        refuse = null;
        pass(async, const Duration(seconds: 5));
        expect(events('items').single['items'], one(7));
        expect(m.done, isTrue);
      });
    });

    test('the end during a report: what came since goes too', () {
      fakeAsync((async) {
        var ms = 7;
        final bodies = <Map<String, Object?>>[];
        final m = ExamMonitorReporter(
          activityId: 'q1',
          userId: 's1',
          runNo: 1,
          deviceId: 'dev-a',
          device: (client: 'web', os: 'windows', browser: 'chrome'),
          clock: () => now,
          elapsed: _still,
          listen: false,
          send: (body) async {
            bodies.add(jsonDecode(jsonEncode(body)) as Map<String, Object?>);
            await Future<void>.delayed(const Duration(seconds: 2));
          },
        )..items = () => one(ms);
        unawaited(m.start());
        pass(async, five + const Duration(seconds: 1));
        expect(holdsItems(bodies.last), isTrue);
        ms = 9;
        m.stop();
        pass(async, const Duration(seconds: 10));
        expect(bodies.where(holdsItems), hasLength(2));
        expect(((bodies.last['events']! as List<Object?>).single! as Map)['items'], one(9));
        expect(m.done, isTrue);
      });
    });

    test('a sign-out sends nothing, but keeps what there is', () {
      fakeAsync((async) {
        final (m, a) = tracked(async);
        a.changed('i1');
        pass(async, const Duration(seconds: 30));
        sent.clear();
        m.cancel();
        pass(async, five);
        expect(sent, isEmpty);
        expect(async.pendingTimers, isEmpty);
        expect(kept(async), {
          'i1': [30000, 1],
        });
        expect(kept(async, user: 's2'), isNull);
        expect(kept(async, run: 2), isNull);
      });
    });

    test('a final refusal ends them', () {
      fakeAsync((async) {
        final (m, a) = tracked(async);
        a.changed('i1');
        refuse = (_) => const AppError(code: 'exam.errMonitorClosed', status: 409);
        pass(async, const Duration(minutes: 1));
        refuse = null;
        a.active('i1');
        pass(async, five * 2);
        m.stop();
        async.flushMicrotasks();
        expect(events('items'), isEmpty);
        expect(m.done, isTrue);
        expect(kept(async), {
          'i1': [60000, 1],
        });
      });
    });

    test('refused at the end the last one is not tried again', () {
      run((async, m) {
        m.items = () => one(7);
        var tries = 0;
        refuse = (body) {
          expect(holdsItems(body), isTrue);
          tries++;
          return const AppError(code: 'exam.errMonitorClosed', status: 409);
        };
        m.stop();
        async.flushMicrotasks();
        expect(m.done, isTrue);
        pass(async, five * 2);
        expect(tries, 1);
      });
    });

    test('kept with the report, when the page is hidden and at the end, not on every change', () {
      fakeAsync((async) {
        final (m, a) = tracked(async);
        a.changed('i1');
        pass(async, const Duration(minutes: 4));
        expect(kept(async), isNull);
        pass(async, const Duration(minutes: 1));
        expect(kept(async), {
          'i1': [60000, 1],
        });
        a.changed('i2');
        m.onLifecycle(AppLifecycleState.hidden);
        expect(kept(async), {
          'i1': [60000, 1],
          'i2': [0, 1],
        });
        m.onLifecycle(AppLifecycleState.resumed);
        a.changed('i2');
        m.stop();
        async.flushMicrotasks();
        expect(kept(async)!['i2'], [0, 2]);
        // The time ends with the monitor.
        pass(async, const Duration(minutes: 1));
        expect(told(events('items').last), {'i1': (60000, 1), 'i2': (0, 2)});
        expect(a.totals().last['ms'], 0);
      });
    });

    test('after a reload the totals go on, and what was not sent goes with the next report', () {
      fakeAsync((async) {
        final (first, a) = tracked(async);
        a.changed('i1');
        pass(async, const Duration(seconds: 40));
        first.onLifecycle(AppLifecycleState.hidden);
        async.flushMicrotasks();
        // The page is gone: nothing more of the first one.
        refuse = (_) => const AppError.network();
        first.cancel();
        refuse = null;
        sent.clear();
        now += 3600000;
        final (second, b) = tracked(async);
        expect(events('items'), isEmpty);
        b.changed('i2');
        pass(async, five);
        expect(told(events('items').single), {'i1': (40000, 1), 'i2': (60000, 1)});
        second.cancel();
      });
    });

    test('a second tab goes on from the totals of an open one, but does not store its own', () {
      fakeAsync((async) {
        final (first, a) = tracked(async);
        a.changed('i1');
        pass(async, const Duration(seconds: 40));
        first
          ..onLifecycle(AppLifecycleState.hidden)
          ..onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        // Everything of the first one is sent: only its totals say that it is there.
        expect(first.pending, isEmpty);
        final (second, b) = tracked(async, tabOpen: (tab) async => tab == first.tab);
        b.changed('i2');
        pass(async, five);
        second
          ..onLifecycle(AppLifecycleState.hidden)
          ..stop();
        async.flushMicrotasks();
        expect(told(events('items').last), {'i1': (40000, 1), 'i2': (60000, 1)});
        expect(kept(async)!.keys, ['i1']);
        first.cancel();
      });
    });
  });

  group('another account', () {
    test('nothing of the last one is sent any more, retries included; it stays on the device', () {
      fakeAsync((async) {
        refuse = (_) => const AppError.network();
        final m = reporter();
        final all = ExamMonitors()..add(m);
        unawaited(m.start());
        async.flushMicrotasks();
        m.onLifecycle(AppLifecycleState.hidden);
        now += 9000;
        refuse = null;
        all.keep('s1');
        m.onSignal(MonitorSignal.copy);
        all.keep(null);
        async.elapse(const Duration(minutes: 10));
        expect(sent, isEmpty);
        expect(async.pendingTimers, isEmpty);
        MonitorBacklog? kept;
        unawaited(const ExamMonitorStore().load('q1').then((b) => kept = b));
        async.flushMicrotasks();
        expect(kept?.userId, 's1');
      });
    });

    test('a page left before the sign-out does not try again after it', () {
      fakeAsync((async) {
        final m = reporter();
        final all = ExamMonitors()..add(m);
        unawaited(m.start());
        async.flushMicrotasks();
        sent.clear();
        refuse = (_) => const AppError.network();
        m.onSignal(MonitorSignal.copy);
        m.dispose();
        async.flushMicrotasks();
        refuse = null;
        all.keep('s2');
        async.elapse(const Duration(minutes: 10));
        expect(sent, isEmpty);
      });
    });

    test('signing out reaches them', () {
      fakeAsync((async) {
        final container = ProviderContainer();
        final m = reporter();
        container.read(examMonitorsProvider).add(m);
        unawaited(m.start());
        async.flushMicrotasks();
        sent.clear();
        m.onSignal(MonitorSignal.copy);
        container.read(authStateProvider.notifier).set(const SignedOut());
        async.elapse(const Duration(minutes: 10));
        expect(sent, isEmpty);
        container.dispose();
      });
    });

    test('its backlog is dropped, not sent', () {
      fakeAsync((async) {
        unawaited(const ExamMonitorStore().save('q1', const MonitorBacklog(userId: 's2', runNo: 1, events: [], leftAt: 900000)));
        async.flushMicrotasks();
        final m = reporter(tabOpen: (_) async => true);
        unawaited(m.start());
        async.flushMicrotasks();
        expect(events('leave'), isEmpty);
        MonitorBacklog? kept;
        unawaited(const ExamMonitorStore().load('q1').then((b) => kept = b));
        async.flushMicrotasks();
        expect(kept, isNull);
        m.cancel();
      });
    });
  });

  test('a final refusal is told once', () {
    final told = <String>[];
    refuse = (_) => const AppError(code: 'exam.errMonitorClosed', status: 409);
    withReporter(() => reporter(onRefused: told.add), (async, m) {
      async.elapse(const Duration(minutes: 5));
      expect(told, ['exam.errMonitorClosed']);
    });
  });

  test('UniCou’s own picker excuses leaving full screen, but not for longer than its allowance', () {
    fakeAsync((async) {
      final picking = Completer<void>();
      expect(ownPickerExcuses.value, isFalse);
      unawaited(whileOwnPicker(() => picking.future));
      expect(ownPickerExcuses.value, isTrue);
      async.elapse(ownPickerAllowance + const Duration(seconds: 1));
      expect(ownPickerExcuses.value, isFalse);
      expect(ownPickerOpen, isTrue);
      picking.complete();
      async.flushMicrotasks();
      expect(ownPickerOpen, isFalse);
      final short = Completer<void>();
      unawaited(whileOwnPicker(() => short.future));
      short.complete();
      async.flushMicrotasks();
      expect(ownPickerExcuses.value, isFalse);
      expect(async.pendingTimers, isEmpty);
    });
  });
}
