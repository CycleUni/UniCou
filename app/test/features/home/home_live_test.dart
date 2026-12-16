import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/home/home_live.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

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
}
