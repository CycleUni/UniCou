import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/home_relay.dart';
import 'package:unicou_app/core/realtime/live_controller.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/home/home_live.dart';
import 'package:unicou_app/features/home/home_page.dart';
import 'package:unicou_app/features/home/home_repository.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../../helpers/app_return.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/saved_pages.dart' show offline;
import 'home_fixtures.dart';

void main() {
  testWidgets('Home opens the per-user live channel; a nudge or a reconnect re-reads GET /me/home', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /me/live/ticket': (o) async => json({
        'ticket': 't',
        'expires_in': 60,
        'protocols': ['unicou.v1', 'ticket.t'],
      }),
    });
    await bootApp(tester, api, location: '/home');
    await tester.pump();
    final conn = api.live.last;
    expect(conn.uri.path, '/api/v1/me/live/ws');
    conn.open();
    await tester.pump();
    expect(conn.sentTypes, contains('hello'));
    final before = api.calls('GET', '/me/home').length;

    // First snapshot: Home just loaded, nothing to re-read.
    conn.push('snapshot');
    await tester.pump(const Duration(seconds: 1));
    expect(api.calls('GET', '/me/home').length, before);

    // Two nudges close together: one reload, after the debounce and a random spread (so a whole class does not
    // reload at the same instant).
    conn
      ..push('home.changed', data: {'course_id': 'c1', 'kind': 'attendance'})
      ..push('home.changed', data: {'course_id': 'c2', 'kind': 'activity'});
    await tester.pump(homeNudgeDebounce - const Duration(milliseconds: 1));
    expect(api.calls('GET', '/me/home').length, before);
    await tester.pump(homeNudgeSpread + const Duration(milliseconds: 2));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/me/home').length, before + 1);
  });

  testWidgets('a nudge with its row updates Home in place (no GET /me/home); the first connect uses the summary ticket', (tester) async {
    const protocols = ['unicou.v1', 'ticket.h'];
    final ticket = {'ticket': 'h', 'expires_in': 60, 'protocols': protocols};
    final home = {...homeJson(), 'live_ticket': ticket};
    final api = await signedInApi({...courseRoutes(), 'GET /me/home': (o) async => json(home)});
    await bootApp(tester, api, location: '/home');
    await tester.pump();
    await tester.pump();
    final conn = api.live.last;
    expect(conn.uri.path, '/api/v1/me/live/ws');
    expect(api.calls('POST', '/me/live/ticket'), isEmpty);
    conn.open();
    await tester.pump();
    conn.push('snapshot');
    await tester.pump(const Duration(seconds: 1));
    final before = api.calls('GET', '/me/home').length;

    final row = live('at1', kind: 'attendance', title: '第 5 週點名');
    conn.push('home.changed', data: {'course_id': 'c1', 'kind': 'attendance', 'op': 'upsert', 'item': row});
    await tester.pump();
    await tester.pump(homeNudgeDebounce + homeNudgeSpread + const Duration(milliseconds: 2));
    expect(find.text('第 5 週點名'), findsOneWidget);

    conn.push('home.changed', data: {'course_id': 'c1', 'kind': 'attendance', 'op': 'remove', 'id': 'at1'});
    await tester.pump();
    await tester.pump(homeNudgeDebounce + homeNudgeSpread + const Duration(milliseconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('第 5 週點名'), findsNothing);
    expect(api.calls('GET', '/me/home').length, before);
  });

  testWidgets('in a course the row comes over the course socket while no other copy of the App has Home open', (tester) async {
    final ticket = {
      'ticket': 't',
      'expires_in': 60,
      'protocols': ['unicou.v1', 'ticket.t'],
    };
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /me/live/ticket': (o) async => json(ticket),
      'POST /courses/c1/live/ticket': (o) async => json(ticket),
    });
    await bootApp(tester, api, location: '/home');
    await tester.pump();
    final home = api.live.last..open();
    await tester.pump();
    home.push('snapshot', data: {'alone': true});
    await tester.pump(const Duration(seconds: 1));

    // The course page above the shell: both sockets are up, and the course is told.
    final container = ProviderScope.containerOf(tester.element(find.byType(HomePage)));
    final sub = container.listen(liveProvider('c1'), (_, _) {});
    addTearDown(sub.close);
    await tester.pump(const Duration(milliseconds: 50));
    final course = api.live.last..open();
    expect(course, isNot(home));
    await tester.pump();
    final hello = course.sent.single['data'] as Map<String, dynamic>;
    expect(hello['home'], isTrue);
    expect((home.sent.single['data'] as Map<String, dynamic>)['device_id'], hello['device_id']);
    course.push('snapshot');
    await tester.pump();

    final before = api.calls('GET', '/me/home').length;
    final row = live('at1', kind: 'attendance', title: '第 5 週點名');
    course.push('home.changed', data: {'course_id': 'c1', 'kind': 'attendance', 'op': 'upsert', 'item': row});
    await tester.pump();
    await tester.pump(homeNudgeDebounce + homeNudgeSpread + const Duration(milliseconds: 2));
    expect(find.text('第 5 週點名'), findsOneWidget);
    expect(api.calls('GET', '/me/home').length, before);

    // Home opens on another device, closes there again, and this copy's own Home socket drops: the course hears each time.
    List<Object?> told() => [
      for (final m in course.sent)
        if (m['type'] == 'home') (m['data'] as Map<String, dynamic>)['alone'],
    ];
    home.push('home.alone', data: {'alone': false});
    await tester.pump();
    expect(told(), [false]);
    home.push('home.alone', data: {'alone': true});
    await tester.pump();
    expect(told(), [false, true]);
    home.serverClose(1006);
    await tester.pump();
    expect(told(), [false, true, false]);
  });

  testWidgets('a server that does not say it leaves Home changes to its own socket', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /me/live/ticket': (o) async => json({
        'ticket': 't',
        'expires_in': 60,
        'protocols': ['unicou.v1', 'ticket.t'],
      }),
    });
    await bootApp(tester, api, location: '/home');
    await tester.pump();
    final container = ProviderScope.containerOf(tester.element(find.byType(HomePage)));
    api.live.last.open();
    await tester.pump();
    api.live.last.push('snapshot');
    await tester.pump();
    expect(container.read(homeRelayProvider).alone.value, isFalse);
  });

  /// Longer than the debounce and the spread together.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(homeNudgeDebounce + homeNudgeSpread + const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  final ticket = {
    'ticket': 't',
    'expires_in': 60,
    'protocols': ['unicou.v1', 'ticket.t'],
  };

  /// A start without a connection, which is back when the socket gets through.
  Future<FakeApi> startOffline(WidgetTester tester, {required Future<FakeResponse> Function(int read) home}) async {
    var online = false;
    var reads = 0;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/home': (o) => online ? home(++reads) : Future.sync(() => offline(o)),
      'POST /me/live/ticket': (o) async => online ? json(ticket) : offline(o),
    });
    await bootApp(tester, api, location: '/home', settle: false);
    expect(api.calls('GET', '/me/home'), hasLength(1));
    expect(find.byType(ErrorView), findsOneWidget);
    online = true;
    for (var i = 0; i < 120 && api.live.connections.isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    api.live.last.open();
    await tester.pump();
    return api;
  }

  testWidgets('started offline: the first snapshot reads Home, once', (tester) async {
    final api = await startOffline(
      tester,
      home: (_) async => json(homeJson(live: [live('at1', title: '第 5 週點名')])),
    );
    expect(api.calls('GET', '/me/home'), hasLength(1));
    api.live.last.push('snapshot');
    await settle(tester);
    expect(api.calls('GET', '/me/home'), hasLength(2));
    expect(find.text('第 5 週點名'), findsOneWidget);
    await settle(tester);
    expect(api.calls('GET', '/me/home'), hasLength(2));
  });

  for (final early in [true, false]) {
    testWidgets('started offline, and Home is being read ${early ? 'as the snapshot comes' : 'before its wait is over'}: no second read', (
      tester,
    ) async {
      final answer = Completer<FakeResponse>();
      final api = await startOffline(tester, home: (_) => answer.future);
      final c = ProviderScope.containerOf(tester.element(find.byType(HomePage)));
      if (early) c.invalidate(homeProvider);
      await tester.pump();
      api.live.last.push('snapshot');
      await tester.pump(const Duration(milliseconds: 50));
      if (!early) c.invalidate(homeProvider);
      await tester.pump(homeNudgeDebounce + homeNudgeSpread + const Duration(seconds: 1));
      expect(api.calls('GET', '/me/home'), hasLength(2));
      answer.complete(json(homeJson()));
      await settle(tester);
      expect(api.calls('GET', '/me/home'), hasLength(2));
    });
  }

  testWidgets('an ordinary start: the first snapshot reads nothing', (tester) async {
    final api = await signedInApi({...courseRoutes(), 'POST /me/live/ticket': (o) async => json(ticket)});
    await bootApp(tester, api, location: '/home');
    await tester.pump();
    api.live.last.open();
    await tester.pump();
    api.live.last.push('snapshot');
    await settle(tester);
    expect(api.calls('GET', '/me/home'), hasLength(1));
  });

  testWidgets('back after 4 minutes: no request; after 6: one GET /me/home', (tester) async {
    var now = DateTime.utc(2026, 12, 1, 10);
    final api = await signedInApi({...courseRoutes()});
    await bootApp(tester, api, location: '/home', extra: [clockProvider.overrideWithValue(() => now)]);
    await settle(tester);
    final before = api.calls('GET', '/me/home').length;
    now = now.add(const Duration(minutes: 4));
    leaveAndReturn(tester);
    await settle(tester);
    expect(api.calls('GET', '/me/home'), hasLength(before));
    now = now.add(const Duration(minutes: 2));
    leaveAndReturn(tester);
    await settle(tester);
    expect(api.calls('GET', '/me/home'), hasLength(before + 1));
    // The age counts from that read.
    leaveAndReturn(tester);
    await settle(tester);
    expect(api.calls('GET', '/me/home'), hasLength(before + 1));
  });

  testWidgets('back after 6 minutes with the socket reconnecting: still one GET /me/home', (tester) async {
    var now = DateTime.utc(2026, 12, 1, 10);
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /me/live/ticket': (o) async => json({
        'ticket': 't',
        'expires_in': 60,
        'protocols': ['unicou.v1', 'ticket.t'],
      }),
    });
    await bootApp(tester, api, location: '/home', extra: [clockProvider.overrideWithValue(() => now)]);
    await tester.pump();
    final first = api.live.last..open();
    await tester.pump();
    first.push('snapshot');
    await tester.pump(const Duration(seconds: 1));
    final before = api.calls('GET', '/me/home').length;
    // Long enough in the background for a native app to drop the socket.
    leaveApp(tester);
    await tester.pump(liveBackgroundGrace + const Duration(seconds: 1));
    now = now.add(const Duration(minutes: 6));
    returnToApp(tester);
    await tester.pump(const Duration(milliseconds: 50));
    final again = api.live.last;
    expect(again, isNot(first));
    again.open();
    await tester.pump();
    again.push('snapshot');
    await settle(tester);
    expect(api.calls('GET', '/me/home'), hasLength(before + 1));
  });

  for (final opens in [true, false]) {
    testWidgets('back with a socket that ${opens ? 'opens a second later' : 'never opens'}: exactly one GET /me/home', (tester) async {
      var now = DateTime.utc(2026, 12, 1, 10);
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /me/live/ticket': (o) async => json({
          'ticket': 't',
          'expires_in': 60,
          'protocols': ['unicou.v1', 'ticket.t'],
        }),
      });
      await bootApp(tester, api, location: '/home', extra: [clockProvider.overrideWithValue(() => now)]);
      await tester.pump();
      final first = api.live.last..open();
      await tester.pump();
      first.push('snapshot');
      await tester.pump(const Duration(seconds: 1));
      final before = api.calls('GET', '/me/home').length;
      leaveApp(tester);
      await tester.pump(liveBackgroundGrace + const Duration(seconds: 1));
      now = now.add(const Duration(minutes: 6));
      returnToApp(tester);
      await tester.pump(const Duration(seconds: 1));
      if (opens) {
        final again = api.live.last;
        expect(again, isNot(first));
        again.open();
        await tester.pump();
        again.push('snapshot');
      }
      await settle(tester);
      expect(api.calls('GET', '/me/home'), hasLength(before + 1));
    });
  }

  testWidgets('a read that failed counts as old; the page stays meanwhile and after a failure, no skeleton', (tester) async {
    var now = DateTime.utc(2026, 12, 1, 10);
    Completer<FakeResponse>? held;
    final home = homeJson(
      live: [live('at1', kind: 'attendance', title: '第 5 週點名')],
    );
    final api = await signedInApi({...courseRoutes(), 'GET /me/home': (o) async => held == null ? json(home) : held.future});
    await bootApp(tester, api, location: '/home', extra: [clockProvider.overrideWithValue(() => now)]);
    await settle(tester);
    final before = api.calls('GET', '/me/home').length;

    held = Completer<FakeResponse>();
    now = now.add(const Duration(minutes: 6));
    leaveAndReturn(tester);
    await tester.pump(homeNudgeDebounce + homeNudgeSpread);
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.calls('GET', '/me/home'), hasLength(before + 1));
    expect(find.text('第 5 週點名'), findsOneWidget);
    expect(find.byKey(const ValueKey('skeleton')), findsNothing);
    // Already under way: not asked for again.
    leaveAndReturn(tester);
    await tester.pump(homeNudgeDebounce + homeNudgeSpread);
    expect(api.calls('GET', '/me/home'), hasLength(before + 1));
    held.complete(FakeResponse.error(503, 'common.errInternal'));
    await settle(tester);
    expect(find.text('第 5 週點名'), findsOneWidget);
    expect(find.byType(ErrorView), findsNothing);

    held = null;
    leaveAndReturn(tester);
    await settle(tester);
    expect(api.calls('GET', '/me/home'), hasLength(before + 2), reason: 'whatever its age');
  });

  testWidgets('a return reads no timetable or course that nobody opened', (tester) async {
    var now = DateTime.utc(2026, 12, 1, 10);
    final api = await signedInApi({...courseRoutes()});
    final c = await bootApp(tester, api, location: '/questions', extra: [clockProvider.overrideWithValue(() => now)]);
    await settle(tester);
    final before = api.requests.length;
    now = now.add(const Duration(minutes: 6));
    leaveAndReturn(tester);
    await settle(tester);
    expect([for (final r in api.requests.skip(before)) r.path], isNot(anyOf(contains('/me/timetable'), contains('/courses/c1'))));
    expect(currentPath(c), '/questions');
  });
}
