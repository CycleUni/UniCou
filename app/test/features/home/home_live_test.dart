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
}
