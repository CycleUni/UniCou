import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/core/platform/device_id.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';

import '../../helpers/fake_live.dart';

class Harness {
  Harness({this.ticketError}) {
    socket = LiveSocket(
      uri: Uri.parse('ws://api.test/api/v1/courses/c1/live/ws'),
      connector: connector.call,
      fetchProtocols: () async {
        tickets++;
        final e = ticketError;
        if (e != null) throw e;
        return ['unicou.v1', 'ticket.t$tickets'];
      },
      helloExtra: () => {'client': 'web', 'device_id': 'd1'},
      random: Random(1),
      nowMs: () => now,
      canRetry: () => canRetry,
    );
    socket.events.listen(events.add);
  }

  final connector = FakeConnector();
  final events = <LiveEnvelope>[];
  late final LiveSocket socket;
  AppError? ticketError;
  int tickets = 0;
  int now = 1000;
  bool canRetry = true;
}

void main() {
  test('backoff ceiling doubles from 2 s to a 30 s cap, with full jitter', () {
    final r = Random(7);
    for (var attempt = 1; attempt <= 10; attempt++) {
      final ceiling = min(30000, 2000 * pow(2, attempt - 1));
      final ms = backoffDelay(attempt, r).inMilliseconds;
      expect(ms, inInclusiveRange(1000, ceiling));
    }
    final spread = {for (var i = 0; i < 50; i++) backoffDelay(6, r).inMilliseconds};
    expect(spread.length, greaterThan(10), reason: 'full jitter spreads over the whole range');
  });

  test('connect: ticket → subprotocols → hello with last_seq and device', () {
    fakeAsync((t) {
      final h = Harness();
      h.socket.start();
      t.flushMicrotasks();
      expect(h.connector.last.protocols, ['unicou.v1', 'ticket.t1']);
      expect(h.socket.status.value, LiveStatus.connecting);
      h.connector.last.open();
      t.flushMicrotasks();
      expect(h.socket.status.value, LiveStatus.open);
      expect(h.connector.last.sent.single, {
        'type': 'hello',
        'data': {'last_seq': null, 'client': 'web', 'device_id': 'd1'},
      });
    });
  });

  test('events: snapshot sets last_seq, duplicates are dropped, gaps are accepted (audience filtering)', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      final c = h.connector.last
        ..push('snapshot', seq: 10, data: {'attendance': <Object>[]})
        ..push('attendance.opened', seq: 11)
        ..push('attendance.opened', seq: 11)
        ..push('attendance.updated', seq: 15)
        ..push('attendance.code', data: {'code': '123456'});
      t.flushMicrotasks();
      expect(c.sent, hasLength(1));
      expect(h.events.map((e) => e.type), ['snapshot', 'attendance.opened', 'attendance.updated', 'attendance.code']);
      expect(h.socket.lastSeq, 15);
    });
  });

  test('reconnect resumes with last_seq and a fresh ticket; 3 failures mark it degraded', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.connector.last.push('snapshot', seq: 42);
      t.flushMicrotasks();
      h.connector.last.serverClose(1006);
      t.flushMicrotasks();
      expect(h.socket.status.value, LiveStatus.reconnecting);
      t.elapse(dropSpread);
      expect(h.connector.connections, hasLength(2));
      expect(h.connector.last.protocols.last, 'ticket.t2');
      h.connector.last.failHandshake();
      t.flushMicrotasks();
      t.elapse(const Duration(seconds: 2));
      h.connector.last.failHandshake();
      t.flushMicrotasks();
      expect(h.socket.failures, 3);
      expect(h.socket.degraded.value, isTrue);
      t.elapse(const Duration(seconds: 3));
      h.connector.last.open();
      t.flushMicrotasks();
      expect(h.socket.degraded.value, isFalse);
      expect(h.connector.last.sent.first['data'], containsPair('last_seq', 42));
    });
  });

  test('nobody using the app: a dropped socket is not redialed (owed); resume dials it', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.canRetry = false;
      h.connector.last.serverClose(1006);
      t.flushMicrotasks();
      t.elapse(const Duration(minutes: 10));
      expect(h.connector.connections, hasLength(1), reason: 'no ticket request, no dial while away');
      expect(h.tickets, 1);
      expect(h.socket.reconnectOwed, isTrue);

      h.canRetry = true;
      h.socket.resume();
      t.flushMicrotasks();
      expect(h.connector.connections, hasLength(2));
      expect(h.socket.reconnectOwed, isFalse);
    });
  });

  test('gives up after ${LiveSocket.maxAttempts} failures in a row until resume, with a fresh budget', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      for (var i = 0; i < LiveSocket.maxAttempts; i++) {
        h.connector.last.failHandshake();
        t.flushMicrotasks();
        t.elapse(const Duration(seconds: 40));
      }
      expect(h.connector.connections, hasLength(LiveSocket.maxAttempts));
      expect(h.socket.reconnectOwed, isTrue);
      t.elapse(const Duration(hours: 1));
      expect(h.connector.connections, hasLength(LiveSocket.maxAttempts), reason: 'no redial all night');

      h.socket.resume();
      t.flushMicrotasks();
      expect(h.connector.connections, hasLength(LiveSocket.maxAttempts + 1));
      expect(h.socket.failures, 0);
    });
  });

  test('an open socket stays open while nobody uses the app', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.canRetry = false;
      t.elapse(const Duration(hours: 1));
      expect(h.socket.status.value, LiveStatus.open);
    });
  });

  test('a dropped open socket redials within dropSpread, at a random moment per client', () {
    fakeAsync((t) {
      final waits = <int>{};
      for (var seed = 0; seed < 5; seed++) {
        final connector = FakeConnector();
        final socket = LiveSocket(
          uri: Uri.parse('ws://api.test/api/v1/courses/c1/live/ws'),
          connector: connector.call,
          fetchProtocols: () async => ['unicou.v1', 'ticket.t'],
          random: Random(seed),
          nowMs: () => 0,
        )..start();
        t.flushMicrotasks();
        connector.last.open();
        t.flushMicrotasks();
        connector.last.serverClose(1001);
        t.flushMicrotasks();
        var waited = 0;
        while (connector.connections.length < 2 && waited <= dropSpread.inMilliseconds) {
          t.elapse(const Duration(milliseconds: 100));
          waited += 100;
        }
        expect(connector.connections, hasLength(2), reason: 'seed $seed');
        waits.add(waited);
        unawaited(socket.dispose());
        t.flushMicrotasks();
      }
      expect(waits.length, greaterThan(1), reason: 'clients of one class do not all redial at the same moment');
    });
  });

  test('4001 reconnects at once; 4008 waits at least 10 s', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.connector.last.serverClose(4001);
      t.flushMicrotasks();
      t.elapse(Duration.zero);
      expect(h.connector.connections, hasLength(2));
      h.connector.last.open();
      t.flushMicrotasks();
      h.connector.last.serverClose(4008);
      t.flushMicrotasks();
      t.elapse(const Duration(seconds: 9));
      expect(h.connector.connections, hasLength(2));
      t.elapse(const Duration(seconds: 2));
      expect(h.connector.connections, hasLength(3));
    });
  });

  test('a second 4001 in a row counts as a failure and backs off instead of redialling at once', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.connector.last.serverClose(4001);
      t.flushMicrotasks();
      t.elapse(Duration.zero);
      expect(h.connector.connections, hasLength(2));
      expect(h.socket.failures, 0);
      h.connector.last.open();
      t.flushMicrotasks();
      h.connector.last.serverClose(4001);
      t.flushMicrotasks();
      t.elapse(Duration.zero);
      expect(h.socket.failures, 1);
      expect(h.connector.connections, hasLength(2), reason: 'the redial now waits (a failure with its jitter)');
    });
  });

  for (final (code, reason) in [(4003, LiveStop.forbidden), (4010, LiveStop.courseGone)]) {
    test('close $code stops for good ($reason)', () {
      fakeAsync((t) {
        final h = Harness()..socket.start();
        t.flushMicrotasks();
        h.connector.last.open();
        t.flushMicrotasks();
        h.connector.last.serverClose(code);
        t.flushMicrotasks();
        t.elapse(const Duration(minutes: 1));
        expect(h.socket.status.value, LiveStatus.closed);
        expect(h.socket.stopReason, reason);
        expect(h.connector.connections, hasLength(1));
        h.socket.reconnectNow();
        t.flushMicrotasks();
        expect(h.connector.connections, hasLength(1));
      });
    });
  }

  test('two running copies of the App (two tabs) never share the id the server replaces sockets by', () {
    final a = ProviderContainer(), b = ProviderContainer();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    expect(a.read(liveClientIdProvider), a.read(liveClientIdProvider));
    expect(a.read(liveClientIdProvider), isNot(b.read(liveClientIdProvider)));
  });

  test('close 4009 (too many pages open) does not redial by itself, only once the page is used again', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.connector.last.serverClose(4009);
      t.elapse(const Duration(minutes: 1));
      expect(h.socket.stopReason, LiveStop.replaced);
      expect(h.connector.connections, hasLength(1));
      h.socket.resume();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      expect(h.connector.connections, hasLength(2));
      expect(h.socket.status.value, LiveStatus.open);
      expect(h.socket.stopReason, LiveStop.none);
    });
  });

  test('a server close 1000 (restart / deploy) is not terminal: it redials like any dropped socket', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.connector.last.serverClose(1000);
      t.flushMicrotasks();
      expect(h.socket.stopReason, LiveStop.none);
      expect(h.socket.status.value, LiveStatus.reconnecting);
      t.elapse(dropSpread + const Duration(seconds: 1));
      t.flushMicrotasks();
      expect(h.connector.connections, hasLength(2));
    });
  });

  test('only a close this side asked for is terminal: dispose does not redial', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.socket.dispose();
      t.flushMicrotasks();
      h.connector.last.serverClose(1000);
      t.flushMicrotasks();
      t.elapse(const Duration(minutes: 1));
      expect(h.socket.stopReason, LiveStop.normal);
      expect(h.socket.status.value, LiveStatus.closed);
      expect(h.connector.connections, hasLength(1));
    });
  });

  for (final (event, reason) in [('course.archived', LiveStop.courseArchived), ('course.deleted', LiveStop.courseGone)]) {
    test('$event then close 4010 stops as $reason', () {
      fakeAsync((t) {
        final h = Harness()..socket.start();
        t.flushMicrotasks();
        h.connector.last.open();
        t.flushMicrotasks();
        h.connector.last.push(event, seq: 5, data: {'course_id': 'c1'});
        t.flushMicrotasks();
        h.connector.last.serverClose(4010);
        t.flushMicrotasks();
        expect(h.socket.status.value, LiveStatus.closed);
        expect(h.socket.stopReason, reason);
      });
    });
  }

  test('a 403 ticket (removed from the course) stops without opening a socket', () {
    fakeAsync((t) {
      final h = Harness(ticketError: const AppError(code: 'common.errForbidden', status: 403))..socket.start();
      t.flushMicrotasks();
      expect(h.socket.stopReason, LiveStop.forbidden);
      expect(h.connector.connections, isEmpty);
    });
  });

  test('network loss while fetching the ticket backs off and retries', () {
    fakeAsync((t) {
      final h = Harness(ticketError: const AppError.network())..socket.start();
      t.flushMicrotasks();
      expect(h.socket.status.value, LiveStatus.reconnecting);
      h.ticketError = null;
      t.elapse(const Duration(seconds: 2));
      expect(h.connector.connections, hasLength(1));
    });
  });

  test('a throttled ticket request waits as long as the server asks', () {
    fakeAsync((t) {
      final h = Harness(
        ticketError: const AppError(code: 'common.errTooManyRequests', status: 429, retryAfter: Duration(seconds: 12)),
      )..socket.start();
      t.flushMicrotasks();
      h.ticketError = null;
      t.elapse(const Duration(seconds: 11));
      expect(h.connector.connections, isEmpty);
      t.elapse(const Duration(seconds: 1));
      expect(h.connector.connections, hasLength(1));
    });
  });

  test('reconnectNow skips the backoff wait (app resumed / network back)', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.failHandshake();
      t.flushMicrotasks();
      h.socket.reconnectNow();
      t.flushMicrotasks();
      expect(h.connector.connections, hasLength(2));
    });
  });

  test('resync asks for a snapshot; view mode is re-sent after reconnect', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.socket.setView('projector');
      h.socket.setView('projector'); // known already: not sent again
      h.connector.last.push('resync');
      t.flushMicrotasks();
      expect(h.connector.last.sentTypes, ['hello', 'view', 'hello']);
      expect(h.connector.last.sent.last['data'], containsPair('last_seq', null));
      h.connector.last.serverClose(1006);
      t.flushMicrotasks();
      t.elapse(dropSpread);
      h.connector.last.open();
      t.flushMicrotasks();
      expect(h.connector.last.sentTypes, ['hello', 'view']);
    });
  });

  test('clock offset is the median of server ts − local time', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      for (final ts in [3000, 3100, 900000]) {
        h.connector.last.push('attendance.code', ts: ts);
      }
      t.flushMicrotasks();
      expect(h.socket.clockOffsetMs, 2100); // median of 2000, 2100, 899000
    });
  });

  group('the clock takes no time from an old event', () {
    /// An open socket whose clock was set by four live frames; what [frames] pushes must not move it.
    void keepsTheClock(void Function(FakeLiveConnection c) frames, {required List<String> applied}) {
      fakeAsync((t) {
        final h = Harness()..socket.start();
        t.flushMicrotasks();
        h.connector.last.open();
        t.flushMicrotasks();
        h.connector.last.push('snapshot', seq: 10, ts: 1000000);
        for (var k = 0; k < 3; k++) {
          h.connector.last.push('attendance.code', ts: 1000000);
        }
        t.flushMicrotasks();
        final before = h.socket.clockOffsetMs;
        h.events.clear();
        frames(h.connector.last);
        t.flushMicrotasks();
        expect(h.socket.clockOffsetMs, before);
        expect(h.events.map((e) => e.type), applied);
      });
    }

    test('replayed after a reconnect: applied, with the time it was stored at', () {
      keepsTheClock((c) {
        for (var k = 0; k < 5; k++) {
          c.push('activity.updated', seq: 11 + k, ts: 1000000 - 240000, replay: true);
        }
      }, applied: List.filled(5, 'activity.updated'));
    });

    test('a duplicate that is dropped, from a server that does not mark its replay', () {
      keepsTheClock((c) {
        for (var k = 0; k < 5; k++) {
          c.push('activity.updated', seq: 6 + k, ts: 1000000 - 240000);
        }
      }, applied: const []);
    });
  });

  test('a live stored event sets the clock', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.connector.last.push('activity.updated', seq: 1, ts: 5000);
      t.flushMicrotasks();
      expect(h.socket.clockOffsetMs, 4000);
    });
  });

  test('suspend drops the socket and keeps last_seq; reconnectNow resumes', () {
    fakeAsync((t) {
      final h = Harness()..socket.start();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      h.connector.last.push('snapshot', seq: 5);
      t.flushMicrotasks();
      h.socket.suspend();
      t.flushMicrotasks();
      expect(h.connector.last.closedByClient, isTrue);
      t.elapse(const Duration(minutes: 5));
      expect(h.connector.connections, hasLength(1));
      h.socket.reconnectNow();
      t.flushMicrotasks();
      h.connector.last.open();
      t.flushMicrotasks();
      expect(h.connector.last.sent.first['data'], containsPair('last_seq', 5));
    });
  });
}
