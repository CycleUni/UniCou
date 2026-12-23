import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/activity/activity_monitor.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/retry_policy.dart';
import 'package:unicou_app/shared/widgets/async_view.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

const _network = AppError.network();
AppError _status(int s, {Duration? after, Map<String, Object?> extra = const {}}) =>
    AppError(code: 'x.err', status: s, retryAfter: after, extra: extra);

void main() {
  tearDown(() => autoRetryAllowed = () => true);

  test('only failures that may pass by themselves are retried, twice', () {
    for (final e in [_network, _status(502), _status(503), _status(504)]) {
      expect([for (var i = 0; i < 4; i++) appRetry(i, e)], [...autoRetryDelays, null, null], reason: '$e');
    }
    for (final e in <Object>[
      for (final s in [400, 401, 403, 404, 409, 410, 422, 500]) _status(s),
      _status(503, extra: {'reason': 'uniauth_refused'}),
      StateError('bug'),
      const FormatException('bad answer'),
    ]) {
      expect(appRetry(0, e), isNull, reason: '$e');
    }
  });

  test('429 waits as the server says; a long or unknown wait is left to the person', () {
    expect(appRetry(0, _status(429, after: const Duration(seconds: 9))), const Duration(seconds: 9));
    expect(appRetry(0, _status(429, after: const Duration(seconds: 1))), autoRetryDelays.first);
    expect(appRetry(0, _status(429, after: const Duration(minutes: 1))), isNull);
    expect(appRetry(0, _status(429)), isNull);
  });

  test('jitter only lengthens a wait, by at most half', () {
    final saved = retryJitter;
    addTearDown(() => retryJitter = saved);
    retryJitter = () => 1;
    expect(withJitter(const Duration(seconds: 2)), const Duration(seconds: 3));
  });

  testWidgets('nothing is retried while the app is hidden or offline', (tester) async {
    final hook = autoRetryAllowed;
    addTearDown(() => autoRetryAllowed = hook);
    final net = Stream.value([ConnectivityResult.none]);
    final m = ActivityMonitor(connectivity: net);
    autoRetryAllowed = () => ActivityMonitor.current!.active.value;
    await tester.pump();
    expect(ActivityMonitor.current, same(m));
    expect(appRetry(0, _network), isNull);
    m.dispose();
    expect(ActivityMonitor.current, isNull);
  });

  // The whole app watches it from the root: a page without a poll of its own is covered too.
  testWidgets('the running app stops retrying when it goes offline', (tester) async {
    final hook = autoRetryAllowed;
    addTearDown(() => autoRetryAllowed = hook);
    final api = await signedInApi(const {});
    final c = await bootApp(tester, api, location: '/me');
    expect(ActivityMonitor.current, isNotNull);
    autoRetryAllowed = () => ActivityMonitor.current?.active.value ?? true;
    var n = 0;
    final p = FutureProvider<int>((ref) async {
      n++;
      throw _network;
    });
    api.connectivity.add([ConnectivityResult.none]);
    await tester.pump();
    c.listen(p, (_, _) {}, onError: (_, _) {});
    await tester.pump(const Duration(minutes: 1));
    expect(n, 1);
  });

  group('requests of a provider that always fails', () {
    int requests(Object error, {Duration? Function(int, Object)? own, bool press = false}) {
      var n = 0;
      fakeAsync((t) {
        final p = FutureProvider<int>((ref) async {
          n++;
          throw error;
        }, retry: own);
        final c = ProviderContainer(retry: appRetry);
        final sub = c.listen(p, (_, _) {}, onError: (_, _) {});
        t.elapse(const Duration(hours: 1));
        expect(sub.read(), isA<AsyncError<int>>(), reason: 'the error stays: the page shows its button');
        expect(sub.read().isLoading, isFalse);
        if (press) {
          c.invalidate(p);
          t.elapse(const Duration(hours: 1));
        }
        c.dispose();
      });
      return n;
    }

    test('a page: three', () => expect(requests(_network), 3));
    test('a page, a refusal: one', () => expect(requests(_status(404)), 1));
    test('a server fault (500): one', () => expect(requests(_status(500)), 1));
    test('a setting (noRetry): one', () => expect(requests(_network, own: noRetry), 1));
    test('each press of the button after the cap: one', () => expect(requests(_network, press: true), 4));
  });

  testWidgets('a page shows its retry button once the attempts are over, and it works', (tester) async {
    var ok = false;
    var n = 0;
    final p = FutureProvider<String>((ref) async {
      n++;
      return ok ? 'content' : throw _network;
    });
    await pumpApp(
      tester,
      Scaffold(
        body: Consumer(
          builder: (context, ref, _) =>
              AsyncView<String>(value: ref.watch(p), data: Text.new, onRetry: () => ref.invalidate(p), describeError: (_, _) => 'failed'),
        ),
      ),
      settle: false,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('重試'), findsNothing);
    await tester.pump(autoRetryDelays[0]);
    await tester.pump(autoRetryDelays[1]);
    await tester.pumpAndSettle();
    expect(n, 3);
    ok = true;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.text('content'), findsOneWidget);
  });

  group('PollLoop', () {
    test('failures in a row slow it down and end it; retry starts over', () {
      fakeAsync((t) {
        final at = <int>[];
        var stopped = 0;
        final loop = PollLoop(
          delays: const [Duration(seconds: 5)],
          poll: () async {
            at.add(t.elapsed.inSeconds);
            throw _network;
          },
          onStopped: () => stopped++,
        )..start();
        t.elapse(const Duration(hours: 1));
        expect(at, [5, 10, 20, 40, 80]);
        expect((stopped, loop.stopped), (1, true));
        loop.start();
        t.elapse(const Duration(hours: 1));
        expect(at, hasLength(5), reason: 'only the button starts it again');
        loop.retry();
        t.elapse(const Duration(hours: 1));
        expect(at, hasLength(10));
      });
    });

    test('hidden or offline: no requests, and no budget spent', () {
      fakeAsync((t) {
        var n = 0;
        var there = false;
        autoRetryAllowed = () => there;
        final loop = PollLoop(delays: const [Duration(seconds: 5)], poll: () async => n++, onStopped: () {}, maxPolls: 3)..start();
        t.elapse(const Duration(hours: 1));
        expect(n, 0);
        there = true;
        t.elapse(const Duration(hours: 1));
        expect((n, loop.stopped), (3, true));
      });
    });

    test('stop during a request ends it', () {
      fakeAsync((t) {
        late PollLoop loop;
        var n = 0;
        loop = PollLoop(
          delays: const [Duration(seconds: 5)],
          poll: () async {
            n++;
            loop.stop();
          },
          onStopped: () => fail('not given up'),
        )..start();
        t.elapse(const Duration(hours: 1));
        expect(n, 1);
      });
    });
  });

  // Without it Riverpod falls back to its own ten quick retries of every failure.
  test('every app entry point sets the policy', () {
    for (final f in ['lib/main.dart', 'lib/demo/demo_app.dart']) {
      expect(File(f).readAsStringSync(), contains('retry: appRetry'), reason: f);
    }
  });
}
