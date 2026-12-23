import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/timetable/calendar_feed.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

const url1 = 'https://unicou.example/api/v1/calendar/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA.ics';
const url2 = 'https://unicou.example/api/v1/calendar/BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB.ics';

Map<String, dynamic> feedJson({String? url, bool assignments = false, int? fetched}) => {
  'enabled': url != null,
  'url': url,
  'include_assignments': assignments,
  'created_at': url == null ? null : 1,
  'last_fetched_at': fetched,
};

/// A backend keeping one feed: POST makes / resets it, PATCH changes the option, DELETE turns it off. As in the real
/// one only POST answers with the link (the server keeps its hash).
Routes feedRoutes(List<String> log) {
  Map<String, dynamic> state = feedJson();
  var n = 0;
  return {
    'GET /me/calendar-feed': (o) async => json({...state, 'url': null}),
    'POST /me/calendar-feed': (o) async {
      log.add('POST ${bodyOf(o)}');
      state = feedJson(url: n++ == 0 ? url1 : url2, assignments: state['include_assignments'] == true);
      return json(state);
    },
    'PATCH /me/calendar-feed': (o) async {
      log.add('PATCH ${bodyOf(o)}');
      state = {...state, 'include_assignments': bodyOf(o)['include_assignments']};
      return json({...state, 'url': null});
    },
    'DELETE /me/calendar-feed': (o) async {
      log.add('DELETE');
      state = feedJson();
      return const FakeResponse(204, null);
    },
  };
}

void main() {
  test('Android subscribes through Google Calendar', () {
    final u = googleCalendarSubscribeUri(Uri.parse('webcal://unicou.app/cal/abc.ics'));
    expect(u.host, 'calendar.google.com');
    expect(u.queryParameters['cid'], 'webcal://unicou.app/cal/abc.ics');
  });

  test('webcal: the same address with the webcal scheme', () {
    expect(CalendarFeed.fromJson(feedJson(url: url1)).webcal.toString(), url1.replaceFirst('https', 'webcal'));
    expect(CalendarFeed.off.webcal, isNull);
  });

  testWidgets('turn on, copy, add to a calendar, include due dates, reset, turn off', (tester) async {
    final log = <String>[];
    final opened = <Uri>[];
    String? clip;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final api = await signedInApi(feedRoutes(log));
    await bootApp(
      tester,
      api,
      location: '/me/calendar',
      extra: [
        openCalendarSubscriptionProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
    );
    expect(find.text('行事曆訂閱'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('calendar-feed-enable')));
    await tester.pumpAndSettle();
    expect(log, ['POST {}']);
    expect(find.text(url1), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('calendar-feed-copy')));
    await tester.pumpAndSettle();
    expect(clip, url1);

    await tester.tap(find.byKey(const ValueKey('calendar-feed-subscribe')));
    await tester.pumpAndSettle();
    expect(opened.single.toString(), url1.replaceFirst('https://', 'webcal://'));

    final assignments = find.byKey(const ValueKey('calendar-feed-assignments'));
    await tester.tap(assignments);
    await tester.pumpAndSettle();
    expect(log.last, 'PATCH {include_assignments: true}');
    expect(tester.widget<USwitchRow>(assignments).value, isTrue);
    expect(find.text(url1), findsOneWidget, reason: 'the link stays on screen');
    expect(api.calls('GET', '/me/calendar-feed'), hasLength(1), reason: 'answers are used, not read again');

    await tester.ensureVisible(find.byKey(const ValueKey('calendar-feed-reset')));
    await tester.tap(find.byKey(const ValueKey('calendar-feed-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.text(url2), findsOneWidget);
    expect(find.text(url1), findsNothing);

    await tester.ensureVisible(find.byKey(const ValueKey('calendar-feed-disable')));
    await tester.tap(find.byKey(const ValueKey('calendar-feed-disable')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(log.last, 'DELETE');
    expect(find.byKey(const ValueKey('calendar-feed-enable')), findsOneWidget);
  });

  testWidgets('a failed read is asked once, then only by the button', (tester) async {
    var ok = false;
    final api = await signedInApi({
      ...feedRoutes([]),
      'GET /me/calendar-feed': (o) async => ok ? json(feedJson()) : FakeResponse.error(503, 'common.errUnavailable'),
    });
    await bootApp(tester, api, location: '/me/calendar');
    await tester.pump(const Duration(minutes: 5));
    expect(api.calls('GET', '/me/calendar-feed'), hasLength(1));
    final retry = find.byKey(const ValueKey('error-banner-retry'));
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/me/calendar-feed'), hasLength(2));
    ok = true;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('calendar-feed-enable')), findsOneWidget);
    expect(retry, findsNothing);
  });

  testWidgets('no calendar app: a toast says to copy the link', (tester) async {
    final api = await signedInApi(feedRoutes([]));
    await bootApp(tester, api, location: '/me/calendar', extra: [openCalendarSubscriptionProvider.overrideWithValue((uri) async => false)]);
    await tester.tap(find.byKey(const ValueKey('calendar-feed-enable')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('calendar-feed-subscribe')));
    await tester.pumpAndSettle();
    expect(find.text('找不到可以開啟的行事曆 App，請複製網址後在行事曆中手動訂閱'), findsOneWidget);
  });

  testWidgets('the account menu lists calendar subscription under classes', (tester) async {
    final api = await signedInApi(feedRoutes([]));
    await bootApp(tester, api, location: '/me');
    expect(find.byKey(const ValueKey('account-calendar')), findsOneWidget);
  });
}
