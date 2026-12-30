// The phone remote and the projector that follows it (SDD §22.51.1).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/ui_finders.dart';

const phone = Size(390, 844);
const wide = Size(1280, 900);

Map<String, Object?> _cursor(String? aid, {int item = 0, int screens = 1}) => {'activity_id': aid, 'item': item, 'screens': screens};

Map<String, dynamic> _other = activityJson(id: 'q2', title: '下一個問題');

Future<FakeApi> _api({String status = 'ready', Map<String, Object?>? cursor}) => signedInApi({
  ...activityRoutes(activity: activityJson(status: status)),
  'GET /courses/c1/activities': (o) async => json({
    'results': o.queryParameters['status'] == 'ready' ? [_other, activityJson()] : <Object>[],
    'next_cursor': null,
  }),
  'GET /activities/q2': (o) async => json(_other),
  'GET /activities/q2/stats': (o) async => json({'source': 'live', 'phase': 'ready', 'stats': statsJson()}),
  'GET /courses/c1/projector': (o) async => json(cursor ?? _cursor('q1')),
  'PUT /courses/c1/projector': (o) async => json({...o.data as Map<String, dynamic>, 'screens': 1}),
  'POST /activities/q1/open': (o) async => json({'phase': 'open'}),
  'POST /activities/q1/close': (o) async => json({'status': 'closing'}),
  'PATCH /activities/q1/live': (o) async => json({'revealed': true}),
});

Object? _body(Object? data) => data is String ? jsonDecode(data) : data;

void main() {
  testWidgets('remote: the four buttons are on screen; open calls the activity and keeps the projector on it', (tester) async {
    final api = await _api();
    await bootApp(tester, api, location: '/courses/c1/live/remote', size: phone, settle: false);
    await connectLive(tester, api);

    for (final k in ['open', 'stop', 'reveal', 'next']) {
      expect(find.byKey(ValueKey('remote-$k')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('remote-screen-on')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('remote-open')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/open'), hasLength(1));
    expect(_body(api.calls('PUT', '/courses/c1/projector').single.data), {'activity_id': 'q1', 'item': 0});
  });

  testWidgets('remote: a question that does not load has a retry button', (tester) async {
    final api = await _api();
    final ok = api.routes['GET /activities/q1']!;
    api.routes['GET /activities/q1'] = (o) async => FakeResponse.error(500, 'server.error');
    await bootApp(tester, api, location: '/courses/c1/live/remote', size: phone, settle: false);
    await connectLive(tester, api);
    final retry = find.byKey(const ValueKey('error-banner-retry'));
    expect(retry, findsOneWidget);
    api.routes['GET /activities/q1'] = ok;
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(api.calls('GET', '/activities/q1'), hasLength(2));
  });

  testWidgets('remote: a projector that announces itself while the page loads is not forgotten', (tester) async {
    final api = await _api(cursor: _cursor('q1', screens: 0));
    final list = api.routes['GET /courses/c1/activities']!;
    api.routes['GET /courses/c1/activities'] = (o) async {
      await Future<void>.delayed(const Duration(seconds: 1));
      return list(o);
    };
    await bootApp(tester, api, location: '/courses/c1/live/remote', size: phone, settle: false);
    await tester.pump(const Duration(milliseconds: 100));
    api.live.last.push('projector.cursor', data: _cursor('q1'));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('remote-screen-on')), findsOneWidget);
  });

  testWidgets('remote: stop and reveal while open; no projector is said plainly', (tester) async {
    final api = await _api(status: 'open', cursor: _cursor('q1', screens: 0));
    await bootApp(tester, api, location: '/courses/c1/live/remote', size: phone, settle: false);
    await connectLive(tester, api, activities: [liveActivity()]);
    expect(find.byKey(const ValueKey('remote-screen-off')), findsOneWidget);
    // The suggested button is filled: its words have the colour of its icon, not the page's ink.
    final stop = find.byKey(const ValueKey('remote-stop'));
    final icon = tester.widget<RichText>(
      find.descendant(
        of: find.descendant(of: stop, matching: find.byType(Icon)),
        matching: find.byType(RichText),
      ),
    );
    final words = tester.widget<RichText>(
      find.descendant(
        of: find.descendant(of: stop, matching: find.byType(Text)),
        matching: find.byType(RichText),
      ),
    );
    expect(words.text.style?.color, icon.text.style?.color);

    await tester.tap(find.byKey(const ValueKey('remote-reveal')));
    await tester.pumpAndSettle();
    expect(_body(api.calls('PATCH', '/activities/q1/live').single.data), {'revealed': true});

    await tester.tap(find.byKey(const ValueKey('remote-stop')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/close'), hasLength(1));
    // "Stopped, undo" floats above the four buttons: lying on "next", a tap meant for it would open the question again.
    final card = tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice)));
    expect(card.bottom, lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('remote-open'))).top));
  });

  testWidgets('remote: next puts the next saved question on the projector without opening it', (tester) async {
    final api = await _api(status: 'closed');
    await bootApp(tester, api, location: '/courses/c1/live/remote', size: phone, settle: false);
    await connectLive(tester, api);

    await tester.tap(find.byKey(const ValueKey('remote-next')));
    await tester.pumpAndSettle();
    expect(_body(api.calls('PUT', '/courses/c1/projector').single.data), {'activity_id': 'q2', 'item': 0});
    expect(api.calls('POST', '/activities/q2/open'), isEmpty);
    expect(api.calls('GET', '/activities/q2'), hasLength(1));
    expect(find.byKey(const ValueKey('remote-prompt')), findsOneWidget);
  });

  testWidgets('projector: follows the remote and covers a question that is not open yet', (tester) async {
    final api = await _api(status: 'open');
    await bootApp(tester, api, location: '/courses/c1/live/q1/projector', size: wide, settle: false);
    await connectLive(tester, api, activities: [liveActivity()]);
    // It announced what it shows.
    expect(_body(api.calls('PUT', '/courses/c1/projector').single.data), {'activity_id': 'q1', 'item': 0});

    api.live.last.push('projector.cursor', data: _cursor('q2'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-held')), findsOneWidget);
    expect(find.byKey(const ValueKey('projector-prompt')), findsNothing);
    // Following is not announcing: no echo back.
    expect(api.calls('PUT', '/courses/c1/projector'), hasLength(1));
  });

  testWidgets('live console: the remote is one tap away', (tester) async {
    final api = await _api();
    await bootApp(tester, api, location: '/courses/c1/live', size: phone, settle: false);
    await connectLive(tester, api);
    await tester.ensureVisible(find.byKey(const ValueKey('live-remote')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('live-remote')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('remote-open')), findsOneWidget);
  });
}
