import 'package:fake_async/fake_async.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_controller.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';

import '../../helpers/fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('WS events fold into the provider state; 3 failures switch to polling GET /live', () {
    fakeAsync((t) {
      var polls = 0;
      final api = FakeApi({
        'POST /courses/c1/live/ticket': (o) async => json({
          'ticket': 't',
          'expires_in': 60,
          'protocols': ['unicou.v1', 'ticket.t'],
        }),
        'GET /courses/c1/live': (o) async {
          polls++;
          return json({
            'server_now': 0,
            'attendance': [
              {'attendance_id': 'a1', 'phase': 'closed', 'mode': 'quick', 'title': 'P'},
            ],
            'activities': <Object>[],
          });
        },
      });
      final connector = api.live;
      final c = ProviderContainer(overrides: api.overrides());
      final sub = c.listen(liveProvider('c1'), (_, _) {});
      t.flushMicrotasks();
      t.elapse(Duration.zero);
      expect(connector.connections, hasLength(1));
      connector.last.open();
      t.flushMicrotasks();
      expect(c.read(liveProvider('c1')).status, LiveStatus.open);
      connector.last.push('attendance.opened', seq: 1, data: {'attendance_id': 'a9', 'mode': 'gps'});
      t.flushMicrotasks();
      expect(c.read(liveProvider('c1')).attendance.keys, ['a9']);

      // Three failed attempts in a row → degraded → poll, each wait longer than the last.
      connector.last.serverClose(1006);
      for (var i = 0; i < 2; i++) {
        t.flushMicrotasks();
        // The first redial after an open socket drops waits a random 0..dropSpread.
        t.elapse(dropSpread + const Duration(seconds: 1));
        connector.last.failHandshake();
      }
      t.flushMicrotasks();
      t.elapse(const Duration(milliseconds: 50)); // let the first poll's request finish
      final s = c.read(liveProvider('c1'));
      expect(s.degraded, isTrue);
      expect(s.attendance.keys, ['a1']); // from the poll
      expect(s.stalled, isFalse);
      final before = polls;
      t.elapse(livePollDelays.first);
      expect(polls, before + 1);

      // A background tab or app polls nothing; coming back catches up with one poll at once.
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      final hidden = polls;
      t.elapse(const Duration(minutes: 4));
      expect(polls, hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      t.elapse(const Duration(milliseconds: 50));
      expect(polls, hidden + 1);

      // No fixed beat forever: once the tries are used up it stops and the banner offers a retry button.
      t.elapse(const Duration(minutes: 3));
      expect(c.read(liveProvider('c1')).stalled, isTrue);
      final stalledAt = polls;
      t.elapse(const Duration(minutes: 10));
      expect(polls, stalledAt);
      // Pressing the button is input (the page is no longer idle); input alone does not poll again.
      GestureBinding.instance.pointerRouter.route(const PointerHoverEvent(position: Offset(1, 1)));
      t.elapse(const Duration(milliseconds: 50));
      expect(polls, stalledAt);
      c.read(liveProvider('c1').notifier).retry();
      t.elapse(const Duration(milliseconds: 50));
      expect(polls, stalledAt + 1);
      expect(c.read(liveProvider('c1')).stalled, isFalse);

      sub.close();
      c.dispose();
      t.flushMicrotasks();
      expect(connector.last.closedByClient || connector.last.closeCode != null, isTrue);
    });
  });

  test('while a question is open the polls go on; once it ends the tries run out as usual (SDD §22.47)', () {
    fakeAsync((t) {
      var polls = 0;
      var open = true;
      final api = FakeApi({
        'POST /courses/c1/live/ticket': (o) async => json({
          'ticket': 't',
          'expires_in': 60,
          'protocols': ['unicou.v1', 'ticket.t'],
        }),
        'GET /courses/c1/live': (o) async {
          polls++;
          return json({
            'server_now': 0,
            'attendance': <Object>[],
            'activities': [
              if (open) {'activity_id': 'q1', 'phase': 'open', 'kind': 'question', 'items': <Object>[]},
            ],
          });
        },
      });
      final c = ProviderContainer(overrides: api.overrides());
      final sub = c.listen(liveProvider('c1'), (_, _) {});
      t.flushMicrotasks();
      t.elapse(Duration.zero);
      api.live.last.open();
      t.flushMicrotasks();
      api.live.last.serverClose(1006);
      for (var i = 0; i < 2; i++) {
        t.flushMicrotasks();
        t.elapse(dropSpread + const Duration(seconds: 1));
        api.live.last.failHandshake();
      }
      t.flushMicrotasks();
      void use(Duration d) {
        // Input keeps the page from counting as idle (which pauses polling).
        for (var i = 0; i < d.inMinutes; i++) {
          GestureBinding.instance.pointerRouter.route(const PointerHoverEvent(position: Offset(1, 1)));
          t.elapse(const Duration(minutes: 1));
        }
      }

      use(const Duration(minutes: 5));
      expect(c.read(liveProvider('c1')).stalled, isFalse);
      final before = polls;
      use(const Duration(minutes: 3));
      expect(polls, greaterThanOrEqualTo(before + 2));

      open = false;
      use(const Duration(minutes: 3));
      expect(c.read(liveProvider('c1')).stalled, isTrue);
      final stalledAt = polls;
      use(const Duration(minutes: 5));
      expect(polls, stalledAt);

      sub.close();
      c.dispose();
      t.flushMicrotasks();
    });
  });

  test('a course channel lingers after its last page: back within liveLinger reuses the socket, later it closes', () {
    fakeAsync((t) {
      final api = FakeApi(liveTicketRoutes());
      final c = ProviderContainer(overrides: api.overrides());
      var sub = c.listen(liveProvider('c1'), (_, _) {});
      t.flushMicrotasks();
      t.elapse(Duration.zero);
      api.live.last.open();
      t.flushMicrotasks();

      // Left the course and came back within liveLinger: the same socket, no new dial.
      sub.close();
      t.elapse(liveLinger - const Duration(seconds: 1));
      expect(api.live.last.closedByClient, isFalse);
      sub = c.listen(liveProvider('c1'), (_, _) {});
      t.elapse(const Duration(seconds: 30));
      expect(api.live.connections, hasLength(1));
      expect(api.live.last.closedByClient, isFalse);

      // Gone for longer: the socket closes.
      sub.close();
      t.elapse(liveLinger);
      t.flushMicrotasks();
      expect(api.live.last.closedByClient, isTrue);
      c.dispose();
    });
  });

  test('at most liveLingerMax course channels linger: the one lingering longest closes first', () {
    fakeAsync((t) {
      final ids = [for (var i = 0; i <= liveLingerMax; i++) 'c$i'];
      final api = FakeApi({
        for (final id in ids) ...{
          'POST /courses/$id/live/ticket': (o) async => json({
            'ticket': 't',
            'expires_in': 60,
            'protocols': ['unicou.v1', 'ticket.t'],
          }),
          'GET /courses/$id/live': (o) async => json({'server_now': 0, 'attendance': <Object>[], 'activities': <Object>[]}),
        },
      });
      final c = ProviderContainer(overrides: api.overrides());
      for (final id in ids) {
        final sub = c.listen(liveProvider(id), (_, _) {});
        t.flushMicrotasks();
        t.elapse(Duration.zero);
        api.live.last.open();
        t.flushMicrotasks();
        sub.close();
        t.elapse(const Duration(seconds: 1));
      }
      t.flushMicrotasks();
      final conns = api.live.connections;
      expect(conns.first.closedByClient, isTrue);
      expect(conns.skip(1).every((x) => !x.closedByClient), isTrue);
      c.dispose();
    });
  });

  test('LiveState.serverNow applies the clock offset', () {
    const s = LiveState(offsetMs: 1500);
    expect(s.serverNow(DateTime.fromMillisecondsSinceEpoch(1000)), 2500);
  });
}
