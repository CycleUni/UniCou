import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/home/home_live.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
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

  group('the channel drops and comes back', () {
    // Each answer brings a ticket of its own; the first is used by the first connect.
    Future<FakeApi> start(WidgetTester tester, {bool tickets = true}) async {
      var n = 0;
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /me/home': (o) async => json({
          ...homeJson(),
          if (tickets)
            'live_ticket': {
              'expires_in': 60,
              'protocols': ['unicou.v1', 'ticket.h${++n}'],
            },
        }),
        'POST /me/live/ticket': (o) async => json({
          'expires_in': 60,
          'protocols': ['unicou.v1', 'ticket.post'],
        }),
      });
      await bootApp(tester, api, location: '/home');
      await tester.pump();
      api.live.last.open();
      await tester.pump();
      api.live.last.push('snapshot');
      await tester.pump(const Duration(seconds: 1));
      return api;
    }

    Future<void> back(WidgetTester tester, FakeApi api) async {
      api.live.last.open();
      await tester.pump();
      api.live.last.push('snapshot');
      await tester.pump(homeNudgeDebounce + homeNudgeSpread + const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    (int, int) requests(FakeApi api) => (api.calls('GET', '/me/home').length, api.calls('POST', '/me/live/ticket').length);

    testWidgets('one read of Home brings what was missed and the ticket', (tester) async {
      final api = await start(tester);
      final (homes, posts) = requests(api);
      final opened = api.live.connections.length;
      api.live.last.serverClose(1006);
      while (api.live.connections.length == opened) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(api.live.last.protocols, ['unicou.v1', 'ticket.h2']);
      await back(tester, api);
      expect(requests(api), (homes + 1, posts));
    });

    testWidgets('a slow connect: Home is read again once the channel is open', (tester) async {
      final api = await start(tester);
      final (homes, posts) = requests(api);
      api.live.last.serverClose(1006);
      final opened = api.live.connections.length;
      while (api.live.connections.length == opened) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.pump(homeRereadFresh);
      await back(tester, api);
      expect(requests(api), (homes + 2, posts));
    });

    testWidgets('that connect fails: the next one asks for a ticket, and Home is read once it is open', (tester) async {
      final api = await start(tester);
      final (homes, posts) = requests(api);
      api.live.last.serverClose(1006);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      api.live.last.failHandshake();
      await tester.pump(const Duration(seconds: 60));
      await tester.pump();
      expect(api.live.last.protocols, ['unicou.v1', 'ticket.post']);
      await back(tester, api);
      expect(requests(api), (homes + 2, posts + 1));
    });

    testWidgets('an older server without tickets in Home: a ticket request, Home still read once', (tester) async {
      final api = await start(tester, tickets: false);
      final (homes, posts) = requests(api);
      final opened = api.live.connections.length;
      api.live.last.serverClose(1006);
      while (api.live.connections.length == opened) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await back(tester, api);
      expect(requests(api), (homes + 1, posts + 1));
    });
  });
}
