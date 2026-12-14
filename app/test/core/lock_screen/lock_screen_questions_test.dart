import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/lock_screen/lock_screen_platform.dart';
import 'package:unicou_app/core/lock_screen/lock_screen_questions.dart';
import 'package:unicou_app/core/push/push_messaging.dart';
import 'package:unicou_app/core/realtime/live_state.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/fake_push.dart';

const deviceToken = 'fcm-token-aaaaaaaaaaaaaaaaaaaa';

class FakeLockScreen implements LockScreenPlatform {
  FakeLockScreen({this.isSupported = true, this.canShow = true});
  final bool isSupported;
  final bool canShow;

  /// While set, [supported] waits for it: a sync still running.
  Completer<void>? gate;
  final shown = <LockScreenQuestion>[];
  final ended = <String>[];
  // ignore: close_sinks, test fake lives as long as the test.
  final tokens = StreamController<({String activityId, String token})>.broadcast();

  @override
  Future<bool> supported() async {
    await gate?.future;
    return isSupported;
  }

  @override
  Future<bool> show(LockScreenQuestion q) async {
    shown.add(q);
    return canShow;
  }

  @override
  Future<void> end(String activityId) async => ended.add(activityId);
  final keptOnly = <Set<String>>[];
  @override
  Future<void> endAllExcept(Set<String> keep) async => keptOnly.add(keep);
  @override
  Stream<({String activityId, String token})> get pushTokens => tokens.stream;
}

/// Runs [f] to its end under the widget test's fake clock.
Future<void> settle(WidgetTester tester, Future<void> f) async {
  await tester.pumpAndSettle();
  await f;
}

LiveState state(List<LiveActivity> activities, {bool synced = true}) =>
    LiveState(synced: synced, activities: {for (final a in activities) a.id: a});

void main() {
  test('only open, unanswered questions go on the lock screen: not exams, peer reviews or held questions', () {
    final wanted = lockScreenWanted(
      state([
        const LiveActivity(id: 'q', runNo: 1, phase: 'open'),
        const LiveActivity(id: 'answered', runNo: 1, phase: 'open', submissionRev: 2),
        const LiveActivity(id: 'closed', runNo: 1, phase: 'closing'),
        const LiveActivity(id: 'exam', runNo: 1, phase: 'open', kind: 'exam'),
        const LiveActivity(id: 'peer', runNo: 1, phase: 'open', kind: 'peer'),
        const LiveActivity(id: 'held', runNo: 1, phase: 'open', held: true),
      ]),
    );
    expect(wanted.map((a) => a.id), ['q']);
  });

  group('sync', () {
    late List<Map<String, dynamic>> puts;
    late List<String> deletes;

    Routes routes() => {
      'PUT /me/push-tokens/$deviceToken': (o) async => json({'ok': true}),
      'PUT /activities/a1/live-activity/$deviceToken': (o) async {
        puts.add(bodyOf(o));
        return json({'activity_id': 'a1', 'run_no': 1});
      },
      'DELETE /activities/a1/live-activity/$deviceToken': (o) async {
        deletes.add('a1');
        return const FakeResponse(204, null);
      },
    };

    setUp(() {
      puts = [];
      deletes = [];
    });

    testWidgets('shows an open question, tells the server (with the iOS token), ends it once answered', (tester) async {
      final lock = FakeLockScreen();
      final api = await signedInApi({...courseRoutes(), ...routes()});
      final c = await bootApp(
        tester,
        api,
        extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging()), lockScreenPlatformProvider.overrideWithValue(lock)],
      );
      final s = c.read(lockScreenQuestionsProvider);
      const open = LiveActivity(id: 'a1', runNo: 1, phase: 'open', title: 'Q1', endsAt: 1000);
      await settle(tester, s.sync('c1', state([open]), courseTitle: 'Physics'));
      expect(lock.shown.single.toMap(), {'activity_id': 'a1', 'run_no': 1, 'course_title': 'Physics', 'title': 'Q1', 'ends_at': 1000});
      expect(puts, [
        {'run_no': 1},
      ]);

      // The same state again changes nothing.
      await settle(tester, s.sync('c1', state([open]), courseTitle: 'Physics'));
      expect(lock.shown, hasLength(1));

      lock.tokens.add((activityId: 'a1', token: 'ab' * 32));
      await tester.pumpAndSettle();
      expect(puts.last, {'run_no': 1, 'apns_token': 'ab' * 32});

      await settle(
        tester,
        s.sync(
          'c1',
          state([const LiveActivity(id: 'a1', runNo: 1, phase: 'open', submissionRev: 1)]),
          courseTitle: 'Physics',
        ),
      );
      expect(lock.ended, ['a1']);
      expect(deletes, ['a1']);
      expect(s.shown, isEmpty);
    });

    testWidgets('a state that is not synced yet, or a device without it, shows nothing', (tester) async {
      final lock = FakeLockScreen(isSupported: false);
      final api = await signedInApi({...courseRoutes(), ...routes()});
      final c = await bootApp(
        tester,
        api,
        extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging()), lockScreenPlatformProvider.overrideWithValue(lock)],
      );
      final s = c.read(lockScreenQuestionsProvider);
      await settle(
        tester,
        s.sync(
          'c1',
          state([const LiveActivity(id: 'a1', runNo: 1, phase: 'open')], synced: false),
          courseTitle: '',
        ),
      );
      await settle(
        tester,
        s.sync(
          'c1',
          state([const LiveActivity(id: 'a1', runNo: 1, phase: 'open')]),
          courseTitle: '',
        ),
      );
      expect(lock.shown, isEmpty);
      expect(puts, isEmpty);
    });

    testWidgets('one the device did not show (notifications off) is not sent to the server, nor tried again', (tester) async {
      final lock = FakeLockScreen(canShow: false);
      final api = await signedInApi({...courseRoutes(), ...routes()});
      final c = await bootApp(
        tester,
        api,
        extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging()), lockScreenPlatformProvider.overrideWithValue(lock)],
      );
      final s = c.read(lockScreenQuestionsProvider);
      await settle(
        tester,
        s.sync(
          'c1',
          state([const LiveActivity(id: 'a1', runNo: 1, phase: 'open')]),
          courseTitle: '',
        ),
      );
      await settle(
        tester,
        s.sync(
          'c1',
          state([const LiveActivity(id: 'a1', runNo: 1, phase: 'open')]),
          courseTitle: '',
        ),
      );
      expect(lock.shown, hasLength(1));
      expect(puts, isEmpty);
    });

    testWidgets('a changed timer updates it; times are in device time; leftovers go on the first sync', (tester) async {
      final lock = FakeLockScreen();
      final api = await signedInApi({...courseRoutes(), ...routes()});
      final c = await bootApp(
        tester,
        api,
        extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging()), lockScreenPlatformProvider.overrideWithValue(lock)],
      );
      final s = c.read(lockScreenQuestionsProvider);
      LiveState at(int? endsAt, {int offsetMs = 500}) => LiveState(
        synced: true,
        offsetMs: offsetMs,
        activities: {'a1': LiveActivity(id: 'a1', runNo: 1, phase: 'open', endsAt: endsAt)},
      );
      await settle(tester, s.sync('c1', at(10_000), courseTitle: ''));
      // Whatever an earlier run of the app left on the lock screen goes, except what is wanted now.
      expect(lock.keptOnly, [
        {'a1'},
      ]);
      expect(lock.shown.single.endsAt, 9_500);
      await settle(tester, s.sync('c1', at(10_000), courseTitle: ''));
      // The clock offset, a median, moves a few ms with every live message: the end has not changed.
      await settle(tester, s.sync('c1', at(10_000, offsetMs: 503), courseTitle: ''));
      expect(lock.shown, hasLength(1));
      // The teacher extends the time, then stops the timer: shown again with the new end, registered only once.
      await settle(tester, s.sync('c1', at(70_000), courseTitle: ''));
      await settle(tester, s.sync('c1', at(null), courseTitle: ''));
      expect(lock.shown.map((q) => q.endsAt), [9_500, 69_500, null]);
      expect(puts, hasLength(1));
      expect(lock.keptOnly, hasLength(1));
      expect(lock.ended, isEmpty);
    });

    testWidgets('signing out takes everything off the lock screen', (tester) async {
      final lock = FakeLockScreen();
      final api = await signedInApi({...courseRoutes(), ...routes()});
      final c = await bootApp(
        tester,
        api,
        extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging()), lockScreenPlatformProvider.overrideWithValue(lock)],
      );
      final s = c.read(lockScreenQuestionsProvider);
      await settle(
        tester,
        s.sync(
          'c1',
          state([const LiveActivity(id: 'a1', runNo: 1, phase: 'open')]),
          courseTitle: '',
        ),
      );
      c.read(authStateProvider.notifier).set(const SignedOut());
      await tester.pumpAndSettle();
      expect(lock.keptOnly.last, isEmpty);
      expect(s.shown, isEmpty);
    });

    testWidgets('signing out while a sync is still running leaves nothing behind', (tester) async {
      final lock = FakeLockScreen()..gate = Completer<void>();
      final api = await signedInApi({...courseRoutes(), ...routes()});
      final c = await bootApp(
        tester,
        api,
        extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging()), lockScreenPlatformProvider.overrideWithValue(lock)],
      );
      final s = c.read(lockScreenQuestionsProvider);
      final running = s.sync(
        'c1',
        state([const LiveActivity(id: 'a1', runNo: 1, phase: 'open')]),
        courseTitle: '',
      );
      await tester.pump();
      c.read(authStateProvider.notifier).set(const SignedOut());
      await tester.pump();
      lock.gate!.complete();
      await settle(tester, running);
      await tester.pumpAndSettle();
      expect(lock.keptOnly.last, isEmpty);
      expect(s.shown, isEmpty);
    });

    testWidgets('a registration the server did not take is sent again the next time it is shown', (tester) async {
      final lock = FakeLockScreen();
      var fail = true;
      final api = await signedInApi({
        ...courseRoutes(),
        ...routes(),
        'PUT /activities/a1/live-activity/$deviceToken': (o) async {
          puts.add(bodyOf(o));
          return fail ? FakeResponse.error(503, 'common.errUnavailable') : json({'activity_id': 'a1', 'run_no': 1});
        },
      });
      final c = await bootApp(
        tester,
        api,
        extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging()), lockScreenPlatformProvider.overrideWithValue(lock)],
      );
      final s = c.read(lockScreenQuestionsProvider);
      LiveState at(int endsAt) => state([LiveActivity(id: 'a1', runNo: 1, phase: 'open', endsAt: endsAt)]);
      await settle(tester, s.sync('c1', at(10_000), courseTitle: ''));
      expect(puts, hasLength(1));
      fail = false;
      await settle(tester, s.sync('c1', at(70_000), courseTitle: ''));
      expect(puts, hasLength(2));
      // Taken now: a later change does not register it again.
      await settle(tester, s.sync('c1', at(90_000), courseTitle: ''));
      expect(lock.shown, hasLength(3));
      expect(puts, hasLength(2));
    });

    testWidgets("closing ends it; another course's state leaves it alone; a new run shows again", (tester) async {
      final lock = FakeLockScreen();
      final api = await signedInApi({...courseRoutes(), ...routes()});
      final c = await bootApp(
        tester,
        api,
        extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging()), lockScreenPlatformProvider.overrideWithValue(lock)],
      );
      final s = c.read(lockScreenQuestionsProvider);
      await settle(
        tester,
        s.sync(
          'c1',
          state([const LiveActivity(id: 'a1', runNo: 1, phase: 'open')]),
          courseTitle: '',
        ),
      );
      await settle(tester, s.sync('c2', state([]), courseTitle: ''));
      expect(lock.ended, isEmpty);
      await settle(
        tester,
        s.sync(
          'c1',
          state([const LiveActivity(id: 'a1', runNo: 2, phase: 'open')]),
          courseTitle: '',
        ),
      );
      expect(lock.ended, ['a1']);
      expect(lock.shown.map((q) => q.runNo), [1, 2]);
      await settle(
        tester,
        s.sync(
          'c1',
          state([const LiveActivity(id: 'a1', runNo: 2, phase: 'closed')]),
          courseTitle: '',
        ),
      );
      expect(lock.ended, ['a1', 'a1']);
    });
  });
}
