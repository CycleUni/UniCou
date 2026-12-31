import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/core/time/course_zone.dart';
import 'package:unicou_app/features/friends/friend_scanner.dart';
import 'package:unicou_app/features/friends/friends_repository.dart';
import 'package:unicou_app/features/friends/site_base.dart';
import 'package:unicou_app/features/timetable/timetable_page.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

final mondayMorning = DateTime.utc(2026, 11, 23, 2, 30);
const friendId = '01900000-0000-7000-8000-0000000000f1';
const otherId = '01900000-0000-7000-8000-0000000000f2';
const passToken = '01900000-0000-7000-8000-0000000000f1.59000000.0123456789abcdef0123456789abcdef';

Map<String, dynamic> friendJson(String id, String name, {String? username, bool? visible}) => {
  'user_id': id,
  'username': username,
  'display_name': name,
  'since': 0,
  'timetable_visible': ?visible,
};

Map<String, dynamic> friendsJson({List<Object> friends = const [], List<Object> incoming = const [], List<Object> outgoing = const []}) => {
  'friends': friends,
  'incoming': incoming,
  'outgoing': outgoing,
  'incoming_count': incoming.length,
};

Map<String, dynamic> weekJson(String id, String name, {String? region}) => {
  'user_id': id,
  'display_name': name,
  'periods': periodTable(),
  'courses': [
    {
      'id': 'c9',
      'title': '資料庫管理系統',
      'owner_name': '鍾老師',
      'region': region,
      'periods': periodTable(),
      'meetings': [meetingJson('m9', 1, 0, 1)],
    },
  ],
  'entries': <Object>[],
};

Map<String, dynamic> profileJson({String relationship = 'none', bool open = true, bool timetable = true}) => {
  'user_id': friendId,
  'username': 'lin.wei',
  'display_name': '林同學',
  'friend_requests_open': open,
  'relationship': relationship == 'signedOut' ? null : relationship,
  'timetable': timetable ? weekJson(friendId, '林同學') : null,
};

Routes timetableRoutes(Map<String, dynamic> Function() friends) => {
  ...courseRoutes(),
  'GET /me/timetable': (o) async => json({'periods': periodTable(), 'entries': <Object>[]}),
  'GET /me/friends': (o) async => json(friends()),
};

Map<String, dynamic> meWith({String? username = 'ken', String visibility = 'friends', bool open = true}) => {
  ...meJson(role: 'student', name: '周同學'),
  'username': username,
  'timetable_visibility': visibility,
  'friend_requests_open': open,
};

List<Override> extras({String? scanned}) => [
  clockProvider.overrideWithValue(() => mondayMorning),
  siteBaseProvider.overrideWithValue(Uri.parse('https://unicou.test/')),
  scanAvailableProvider.overrideWithValue(true),
  friendScannerProvider.overrideWithValue((context) async => scanned),
];

Future<void> openSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('friends-open')));
  await tester.pumpAndSettle();
}

void main() {
  group('friends sheet', () {
    testWidgets('no username: a prompt instead of the link and pass; no friend-code UI', (tester) async {
      final api = await signedInApi(timetableRoutes(friendsJson), me: meWith(username: null));
      await bootApp(tester, api, location: '/timetable', size: const Size(1280, 900), extra: extras());
      await openSheet(tester);
      expect(find.text('設定使用者名稱後即可分享個人連結'), findsOneWidget);
      expect(find.byKey(const ValueKey('friends-show-pass')), findsNothing);
      expect(find.byKey(const ValueKey('friends-my-link')), findsNothing);
      // The friend code is gone for good.
      expect(find.byKey(const ValueKey('friends-my-code')), findsNothing);
      expect(find.byKey(const ValueKey('friends-reset-code')), findsNothing);
      expect(find.byKey(const ValueKey('friends-code-input')), findsNothing);
      expect(find.textContaining('好友碼'), findsNothing);
    });

    testWidgets('link, request by @username, and requests both ways with the badge', (tester) async {
      var incoming = [friendJson(friendId, '陳同學', username: 'chen')];
      var outgoing = [friendJson(otherId, '黃同學', username: 'huang')];
      Map<String, dynamic>? sent;
      final api = await signedInApi({
        ...timetableRoutes(() => friendsJson(incoming: incoming, outgoing: outgoing)),
        'POST /me/friends/requests': (o) async {
          sent = bodyOf(o);
          return json({
            'status': 'pending',
            'user': {'user_id': 'u9', 'username': 'wang', 'display_name': '王同學'},
          });
        },
        'POST /me/friends/$friendId/accept': (o) async {
          incoming = [];
          return const FakeResponse(204);
        },
        'DELETE /me/friends/$otherId': (o) async {
          outgoing = [];
          return const FakeResponse(204);
        },
      }, me: meWith());
      await bootApp(tester, api, location: '/timetable', size: const Size(1280, 900), extra: extras());
      // Badge on the bar's friends button, and on timetable in the navigation.
      final friendsBadge = find.descendant(of: find.byKey(const ValueKey('friends-open')), matching: find.byType(UBadge));
      expect(find.descendant(of: friendsBadge, matching: find.text('1')), findsOneWidget);
      expect(tester.widget<UBadge>(find.byKey(const ValueKey('nav-badge-課表'))).count, 1);
      await openSheet(tester);
      expect(find.text('https://unicou.test/@ken'), findsOneWidget);
      expect(find.text('收到的請求'), findsOneWidget);
      expect(find.text('@chen'), findsOneWidget);
      expect(find.text('@huang · 等待對方接受'), findsOneWidget);

      // Local check first: an invalid name keeps the button off.
      await tester.enterText(find.byKey(const ValueKey('friends-username-input')), 'a..b');
      await tester.pump();
      expect(tester.widget<UButton>(find.byKey(const ValueKey('friends-send'))).onPressed, isNull);
      await tester.enterText(find.byKey(const ValueKey('friends-username-input')), '@Wang');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('friends-send')));
      await tester.pumpAndSettle();
      expect(sent, {'username': 'wang'});
      expect(find.text('已送出好友請求給 王同學'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('friend-accept-$friendId')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('friend-incoming-$friendId')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('friend-cancel-$otherId')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('friend-outgoing-$otherId')), findsNothing);
      expect(find.text('目前沒有好友請求'), findsOneWidget);
    });

    testWidgets('decline an incoming request', (tester) async {
      var incoming = [friendJson(friendId, '陳同學', username: 'chen')];
      final api = await signedInApi({
        ...timetableRoutes(() => friendsJson(incoming: incoming)),
        'DELETE /me/friends/$friendId': (o) async {
          incoming = [];
          return const FakeResponse(204);
        },
      }, me: meWith());
      await bootApp(tester, api, location: '/timetable', size: const Size(1280, 900), extra: extras());
      await openSheet(tester);
      await tester.tap(find.byKey(const ValueKey('friend-decline-$friendId')));
      await tester.pumpAndSettle();
      expect(api.calls('DELETE', '/me/friends/$friendId'), hasLength(1));
      expect(find.byKey(const ValueKey('friend-incoming-$friendId')), findsNothing);
    });

    testWidgets('scanning a pass URL sends {pass}; accepted says so', (tester) async {
      Map<String, dynamic>? sent;
      final api = await signedInApi({
        ...timetableRoutes(friendsJson),
        'POST /me/friends/requests': (o) async {
          sent = bodyOf(o);
          return json({
            'status': 'accepted',
            'user': {'user_id': friendId, 'username': 'lin.wei', 'display_name': '林同學'},
          });
        },
      }, me: meWith());
      await bootApp(
        tester,
        api,
        location: '/timetable',
        size: const Size(1280, 900),
        extra: extras(scanned: 'https://unicou.test/@lin.wei?pass=$passToken'),
      );
      await openSheet(tester);
      await tester.tap(find.byKey(const ValueKey('friends-scan')));
      await tester.pumpAndSettle();
      expect(sent, {'pass': passToken});
      expect(find.text('你和 林同學 已成為好友'), findsOneWidget);
    });

    testWidgets('scanning a profile URL opens the profile; anything else is refused', (tester) async {
      final api = await signedInApi({
        ...timetableRoutes(friendsJson),
        'GET /users/@lin.wei': (o) async => json(profileJson()),
      }, me: meWith());
      final c = await bootApp(
        tester,
        api,
        location: '/timetable',
        size: const Size(1280, 900),
        extra: extras(scanned: 'https://unicou.test/@lin.wei'),
      );
      await openSheet(tester);
      await tester.tap(find.byKey(const ValueKey('friends-scan')));
      await tester.pumpAndSettle();
      // Pushed above the timetable, so back returns there.
      expect(find.byKey(const ValueKey('profile-name')), findsOneWidget);
      expect(api.calls('GET', '/users/@lin.wei'), hasLength(1));
      expect(api.calls('POST', '/me/friends/requests'), isEmpty);
      c.read(routerProvider).pop();
      await tester.pumpAndSettle();
      expect(currentPath(c), '/timetable');
    });

    testWidgets('scanning something that is not ours says so', (tester) async {
      final api = await signedInApi(timetableRoutes(friendsJson), me: meWith());
      await bootApp(
        tester,
        api,
        location: '/timetable',
        size: const Size(1280, 900),
        extra: extras(scanned: 'hello world'),
      );
      await openSheet(tester);
      await tester.tap(find.byKey(const ValueKey('friends-scan')));
      await tester.pumpAndSettle();
      expect(find.text('此條碼或連結不是 UniCou 好友條碼或個人連結。請重新掃描。'), findsOneWidget);
    });
  });

  group('friend pass', () {
    testWidgets('counts down by the server, refreshes up to five codes, then pauses until regenerated', (tester) async {
      var issued = 0;
      final api = await signedInApi({
        ...timetableRoutes(friendsJson),
        'GET /me/friends/pass': (o) async {
          issued++;
          return json({
            'token': '$friendId.$issued.0123456789abcdef0123456789abcdef',
            'step_seconds': 30,
            'expires_in_ms': 10000,
            'username': 'ken',
          });
        },
      }, me: meWith());
      await bootApp(tester, api, location: '/timetable', size: const Size(1280, 900), extra: extras());
      await openSheet(tester);
      await tester.tap(find.byKey(const ValueKey('friends-show-pass')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('friend-pass-dialog')), findsOneWidget);
      expect(find.text('@ken'), findsWidgets);
      expect(issued, 1);
      // 10 s left by the server's answer, whatever the device clock says.
      expect(find.text('10 秒後更新'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('7 秒後更新'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pump();
      expect(issued, 2);
      expect(find.text('10 秒後更新'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 10));
        await tester.pump();
      }
      expect(issued, 5);
      expect(find.byKey(const ValueKey('friend-pass-paused')), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(issued, 5);
      expect(find.byKey(const ValueKey('friend-pass-paused')), findsOneWidget);
      expect(find.text('好友條碼已暫停更新'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('friend-pass-regenerate')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(issued, 6);
      expect(find.byKey(const ValueKey('friend-pass-paused')), findsNothing);

      await tester.tap(find.text('關閉'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('friend-pass-dialog')), findsNothing);
    });
  });

  group('friends bar', () {
    testWidgets('a private friend shows the chip, but viewing says the timetable is not shared', (tester) async {
      final api = await signedInApi({
        ...timetableRoutes(
          () => friendsJson(friends: [friendJson(friendId, '林同學', visible: false), friendJson(otherId, '黃同學', visible: true)]),
        ),
        // Changed to private since the list was loaded: the server refuses.
        'GET /me/friends/$otherId/timetable': (o) async => FakeResponse.error(403, 'friends.errTimetableHidden'),
      }, me: meWith());
      await bootApp(tester, api, location: '/timetable', size: const Size(1280, 900), extra: extras());
      await tester.tap(find.byKey(const ValueKey('friend-chip-$friendId')));
      await tester.pumpAndSettle();
      expect(find.text('此好友的課表未公開'), findsOneWidget);
      expect(api.calls('GET', '/me/friends/$friendId/timetable'), isEmpty);

      await tester.tap(find.byKey(const ValueKey('friend-chip-$otherId')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('friend-timetable-hidden')), findsOneWidget);
    });
  });

  group("someone else's course in another zone", () {
    // Periods 1 and 2 in Tokyo, 08:10 there, on this device's clock.
    void placed(FriendTimetable t) {
      final e = readOnlyEntries(t, deviceTime(mondayMorning.millisecondsSinceEpoch)).single;
      expect((e.meeting.weekday, e.meeting.startTime, e.meeting.endTime), (1, '07:10', '09:00'));
      expect(e.readOnly, isTrue);
    }

    test("a friend's week", () => placed(FriendTimetable.fromJson(weekJson(friendId, '林同學', region: 'jp'))));

    testWidgets('a public profile', (tester) async {
      final api = FakeApi({
        'GET /users/@lin.wei': (o) async =>
            json({...profileJson(relationship: 'signedOut'), 'timetable': weekJson(friendId, '林同學', region: 'jp')}),
      });
      await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      placed(tester.widget<ReadOnlyWeek>(find.byKey(const ValueKey('profile-timetable'))).timetable);
    });
  });

  group('public profile', () {
    testWidgets('signed out: a public week shows, with a sign-in button that comes back here', (tester) async {
      final api = FakeApi({'GET /users/@lin.wei': (o) async => json(profileJson(relationship: 'signedOut'))});
      final c = await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      expect(currentPath(c), '/@lin.wei');
      expect(find.text('林同學'), findsWidgets);
      expect(find.text('@lin.wei'), findsWidgets);
      expect(find.byKey(const ValueKey('profile-timetable')), findsOneWidget);
      expect(find.text('資料庫管理系統'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('profile-login')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/login?from=${Uri.encodeComponent('/@lin.wei')}');
    });

    testWidgets('signed out: a hidden week is not mentioned', (tester) async {
      final api = FakeApi({'GET /users/@lin.wei': (o) async => json(profileJson(relationship: 'signedOut', timetable: false))});
      await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      expect(find.text('此使用者的課表未公開'), findsNothing);
      expect(find.byKey(const ValueKey('profile-timetable')), findsNothing);
      expect(find.text('登入後加入好友'), findsOneWidget);
    });

    testWidgets('unknown user: not found', (tester) async {
      final api = FakeApi({'GET /users/@nobody': (o) async => FakeResponse.error(404, 'common.errNotFound')});
      await bootApp(tester, api, location: '/@nobody', size: const Size(1280, 900), extra: extras());
      expect(find.byKey(const ValueKey('profile-not-found')), findsOneWidget);
      expect(find.text('找不到此使用者'), findsOneWidget);
    });

    testWidgets('none: add friend sends the username', (tester) async {
      var rel = 'none';
      Map<String, dynamic>? sent;
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /users/@lin.wei': (o) async => json(profileJson(relationship: rel)),
        'POST /me/friends/requests': (o) async {
          sent = bodyOf(o);
          rel = 'outgoing';
          return json({
            'status': 'pending',
            'user': {'user_id': friendId, 'username': 'lin.wei', 'display_name': '林同學'},
          });
        },
      }, me: meWith());
      await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      await tester.tap(find.byKey(const ValueKey('profile-add')));
      await tester.pumpAndSettle();
      expect(sent, {'username': 'lin.wei'});
      expect(find.text('已送出好友請求給 林同學'), findsOneWidget);
      expect(find.text('已送出請求'), findsOneWidget);
      expect(find.byKey(const ValueKey('profile-cancel')), findsOneWidget);
    });

    testWidgets('none, requests closed: only in person — unless the link carries a pass, which is sent', (tester) async {
      Map<String, dynamic>? sent;
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /users/@lin.wei': (o) async => json(profileJson(open: false)),
        'POST /me/friends/requests': (o) async {
          sent = bodyOf(o);
          return json({
            'status': 'pending',
            'user': {'user_id': friendId, 'username': 'lin.wei', 'display_name': '林同學'},
          });
        },
      }, me: meWith());
      final c = await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      expect(find.text('此使用者僅接受當面掃碼加入'), findsOneWidget);
      expect(find.byKey(const ValueKey('profile-add')), findsNothing);

      c.read(routerProvider).go('/@lin.wei?pass=$passToken');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('profile-add')));
      await tester.pumpAndSettle();
      expect(sent, {'pass': passToken});
    });

    testWidgets('a newer friend pass on the open profile page is the one sent', (tester) async {
      final sent = <Map<String, dynamic>>[];
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /users/@lin.wei': (o) async => json(profileJson(open: false)),
        'POST /me/friends/requests': (o) async {
          sent.add(bodyOf(o));
          return json({
            'status': 'pending',
            'user': {'user_id': friendId, 'username': 'lin.wei', 'display_name': '林同學'},
          });
        },
      }, me: meWith());
      final c = await bootApp(tester, api, location: '/@lin.wei?pass=p1', size: const Size(1280, 900), extra: extras());
      c.read(routerProvider).go('/@lin.wei?pass=p2');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('profile-add')));
      await tester.pumpAndSettle();
      expect(sent, [
        {'pass': 'p2'},
      ]);
    });

    testWidgets('outgoing: cancel deletes the request', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /users/@lin.wei': (o) async => json(profileJson(relationship: 'outgoing')),
        'DELETE /me/friends/$friendId': (o) async => const FakeResponse(204),
      }, me: meWith());
      await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      await tester.tap(find.byKey(const ValueKey('profile-cancel')));
      await tester.pumpAndSettle();
      expect(api.calls('DELETE', '/me/friends/$friendId'), hasLength(1));
    });

    testWidgets('incoming: accept and decline', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /users/@lin.wei': (o) async => json(profileJson(relationship: 'incoming')),
        'POST /me/friends/$friendId/accept': (o) async => const FakeResponse(204),
        'DELETE /me/friends/$friendId': (o) async => const FakeResponse(204),
      }, me: meWith());
      await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      await tester.tap(find.byKey(const ValueKey('profile-accept')));
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/me/friends/$friendId/accept'), hasLength(1));
      await tester.tap(find.byKey(const ValueKey('profile-decline')));
      await tester.pumpAndSettle();
      expect(api.calls('DELETE', '/me/friends/$friendId'), hasLength(1));
    });

    testWidgets('friends: remove asks first', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /users/@lin.wei': (o) async => json(profileJson(relationship: 'friends')),
        'DELETE /me/friends/$friendId': (o) async => const FakeResponse(204),
      }, me: meWith());
      await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      expect(find.text('好友'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('profile-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('profile-remove')));
      await tester.pumpAndSettle();
      expect(api.calls('DELETE', '/me/friends/$friendId'), isEmpty);
      await tester.tap(find.text('確定').last);
      await tester.pumpAndSettle();
      expect(api.calls('DELETE', '/me/friends/$friendId'), hasLength(1));
    });

    testWidgets('self: a link to the settings', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /users/@lin.wei': (o) async => json(profileJson(relationship: 'self')),
      }, me: meWith());
      final c = await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      expect(find.text('這是你的個人頁面。你的課表目前只有好友看得到。'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('profile-settings')));
      await tester.pumpAndSettle();
      expect(topPath(c), '/me/privacy');
    });
  });

  group('settings', () {
    Future<FakeResponse> Function(RequestOptions) patch(Map<String, dynamic> me, List<Map<String, dynamic>> sent) => (o) async {
      final body = bodyOf(o);
      sent.add(body);
      if (body['username'] == 'taken') return FakeResponse.error(409, 'users.errUsernameTaken');
      me.addAll(body);
      return json(me);
    };

    testWidgets('username: checked locally, saved lowercased, taken names explained', (tester) async {
      final me = meWith(username: null);
      final sent = <Map<String, dynamic>>[];
      final api = await signedInApi({'PATCH /me': patch(me, sent)}, me: me);
      final c = await bootApp(tester, api, location: '/me/profile', size: const Size(1280, 900), extra: extras());
      final field = find.byKey(const ValueKey('username-field'));

      await tester.enterText(field, '.ken');
      await tester.tap(find.byKey(const ValueKey('username-save')));
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      expect(find.textContaining('使用者名稱須為 3–20 個字元'), findsOneWidget);

      await tester.enterText(field, 'taken');
      await tester.tap(find.byKey(const ValueKey('username-save')));
      await tester.pumpAndSettle();
      expect(sent.last, {'username': 'taken'});
      expect(find.text('此使用者名稱已被使用。請改用其他名稱。'), findsOneWidget);

      await tester.enterText(field, '@Ken.Chou');
      await tester.tap(find.byKey(const ValueKey('username-save')));
      await tester.pumpAndSettle();
      expect(sent.last, {'username': 'ken.chou'});
      expect((c.read(authStateProvider) as SignedIn).username, 'ken.chou');
      expect(find.text('已更新使用者名稱'), findsOneWidget);
      expect(find.text('https://unicou.test/@ken.chou'), findsOneWidget);
    });

    testWidgets('privacy: visibility and requests each save on their own', (tester) async {
      final me = meWith();
      final sent = <Map<String, dynamic>>[];
      final api = await signedInApi({'PATCH /me': patch(me, sent)}, me: me);
      final c = await bootApp(tester, api, location: '/me/privacy', size: const Size(1280, 900), extra: extras());
      expect(find.text('已接受的好友可以查看'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('privacy-public')));
      await tester.pumpAndSettle();
      expect(sent.last, {'timetable_visibility': 'public'});
      expect(find.text('任何取得連結的人皆可查看，包括未登入的訪客'), findsOneWidget);
      expect((c.read(authStateProvider) as SignedIn).timetableVisibility, TimetableVisibility.public);

      expect(find.text('任何取得你連結的人都可以送出好友請求'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('privacy-requests-open')));
      await tester.pumpAndSettle();
      expect(sent.last, {'friend_requests_open': false});
      expect(find.text('僅接受當面掃描好友條碼加入'), findsOneWidget);
    });
  });
}
