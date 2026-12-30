import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart' show NotifyPrefs;
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/network/providers.dart' show sessionEndedProvider;
import 'package:unicou_app/core/push/push_messaging.dart';
import 'package:unicou_app/core/push/push_service.dart';
import 'package:unicou_app/core/time/clock.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/fake_push.dart';

const token1 = 'fcm-token-aaaaaaaaaaaaaaaaaaaa';

Routes pushRoutes(List<Map<String, dynamic>> registered, List<String> deleted) => {
  'PUT /me/push-tokens/$token1': (o) async {
    registered.add({'token': token1, ...bodyOf(o)});
    return json({'ok': true});
  },
  'PUT /me/push-tokens/fcm-token-cccccccccccccccccccc': (o) async {
    registered.add({'token': 'fcm-token-cccccccccccccccccccc', ...bodyOf(o)});
    return json({'ok': true});
  },
  'DELETE /me/push-tokens/$token1': (o) async {
    deleted.add(token1);
    return const FakeResponse(204, null);
  },
  'POST /auth/logout': (o) async => const FakeResponse(204, null),
};

Routes announcementListRoutes() => {
  'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0}),
};

void main() {
  group('pushRoute', () {
    PushMessage m(String? route) => PushMessage(data: {'v': '1', 'type': 'announcement', 'route': ?route});

    test('course pages only', () {
      expect(pushRoute(m('/courses/c1/announcements')), '/courses/c1/announcements');
      expect(pushRoute(m('/courses/c1/live')), '/courses/c1/live');
      expect(pushRoute(m(null)), isNull);
      expect(pushRoute(m('/admin/users')), '/update', reason: 'a page this version does not know');
      expect(pushRoute(m('https://evil.example/courses/x')), isNull);
      expect(pushRoute(m('//evil.example/courses/x')), isNull);
      expect(pushRoute(m('/courses//evil')), isNull);
      expect(pushRoute(m('/courses/../admin/users')), isNull);
    });

    test('notify prefs decide the foreground banner', () {
      const off = NotifyPrefs(announcement: false);
      expect(pushAllowedByPrefs(off, 'announcement'), isFalse);
      // Unknown types (attendance no longer pushes, D-18) are tolerated.
      expect(pushAllowedByPrefs(off, 'attendance'), isTrue);
      expect(pushAllowedByPrefs(off, 'something_new'), isTrue);
      expect(pushAllowedByPrefs(const NotifyPrefs(activityOpen: false), 'activity'), isFalse);
    });
  });

  group('token registration', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> remembered({String user = 'u1', String token = token1, required Duration ago}) async {
      final at = DateTime.now().subtract(ago).millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        pushRegistrationKey.physical: jsonEncode({'user': user, 'token': token, 'at': at}),
      });
    }

    Future<void> resume(WidgetTester tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    testWidgets('a start within a week of the last registration sends nothing; after a week it registers again', (tester) async {
      final registered = <Map<String, dynamic>>[];
      await remembered(ago: const Duration(days: 2));
      final api = await signedInApi({...courseRoutes(), ...pushRoutes(registered, [])});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging())]);
      expect(registered, isEmpty);
      expect(c.read(pushServiceProvider).registeredToken, token1);
    });

    for (final (why, user, token, days) in [
      ('older than a week', 'u1', token1, 8),
      ('for another account', 'u2', token1, 1),
      ('for another token', 'u1', 'fcm-token-zzzzzzzzzzzzzzzzzzzz', 1),
    ]) {
      testWidgets('a registration $why is sent again', (tester) async {
        final registered = <Map<String, dynamic>>[];
        await remembered(
          user: user,
          token: token,
          ago: Duration(days: days),
        );
        final api = await signedInApi({...courseRoutes(), ...pushRoutes(registered, [])});
        await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(FakePushMessaging())]);
        expect(registered, hasLength(1));
        final saved = jsonDecode((await SharedPreferences.getInstance()).getString(pushRegistrationKey.physical)!) as Map<String, dynamic>;
        expect(saved, containsPair('user', 'u1'));
        expect(saved, containsPair('token', token1));
      });
    }

    testWidgets('notifications turned off in the system settings: the token leaves the account until they are back on', (tester) async {
      final registered = <Map<String, dynamic>>[];
      final deleted = <String>[];
      final push = FakePushMessaging();
      final api = await signedInApi({...courseRoutes(), ...pushRoutes(registered, deleted)});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(registered, hasLength(1));

      push.permitted = false;
      await resume(tester);
      expect(deleted, [token1]);
      expect(c.read(pushServiceProvider).registeredToken, isNull);
      expect((await SharedPreferences.getInstance()).getString(pushRegistrationKey.physical), isNull);
      await resume(tester); // nothing more to remove
      expect(deleted, hasLength(1));

      push.permitted = true;
      await resume(tester);
      expect(registered, hasLength(2));
      expect(push.permissionRequests, 1); // the OS is asked once per launch; resumes only read the setting
    });

    testWidgets('a browser is asked only from the button: nothing on sign-in, then the permission and the token', (tester) async {
      final registered = <Map<String, dynamic>>[];
      final push = FakePushMessaging()
        ..promptsOnSignIn = false
        ..permitted = false;
      final api = await signedInApi({...courseRoutes(), ...pushRoutes(registered, [])});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(push.permissionRequests, 0);
      expect(registered, isEmpty);
      final service = c.read(pushServiceProvider);
      expect(service.webPushAvailable, isTrue);

      var ok = true;
      unawaited(service.enableWeb().then((v) => ok = v)); // refused in the browser's prompt
      await tester.pump(const Duration(milliseconds: 100));
      expect(ok, isFalse);
      expect(registered, isEmpty);

      push.permitted = true;
      unawaited(service.enableWeb().then((v) => ok = v));
      await tester.pump(const Duration(milliseconds: 100));
      expect(ok, isTrue);
      expect(registered, hasLength(1));
      expect(registered.single, containsPair('platform', 'ios')); // the fake's platform; the real one says 'web'
    });

    testWidgets('a notice about the role (it opens the profile page) re-reads the account; other inbox pushes do not', (tester) async {
      final push = FakePushMessaging();
      final api = await signedInApi({...courseRoutes(), ...pushRoutes([], [])});
      await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      final before = api.calls('GET', '/me').length;
      PushMessage inbox(String route) => PushMessage(data: {'v': '1', 'type': 'inbox', 'route': route}, title: 'UniCou', body: 'x');
      push.foreground.add(inbox('/notifications'));
      await tester.pumpAndSettle();
      expect(api.calls('GET', '/me').length, before);
      push.foreground.add(inbox('/me/profile'));
      await tester.pumpAndSettle();
      expect(api.calls('GET', '/me').length, before + 1);
      // A tap in a browser carries the route alone.
      push.opened.add(const PushMessage(data: {'route': '/me/profile'}));
      await tester.pumpAndSettle();
      expect(api.calls('GET', '/me').length, before + 2);
    });

    testWidgets('notifications refused at the prompt: nothing is registered', (tester) async {
      final push = FakePushMessaging()..permitted = false;
      final api = await signedInApi({...courseRoutes(), ...pushRoutes([], [])});
      await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(api.requests.where((r) => r.path.startsWith('/me/push-tokens')), isEmpty);
    });

    testWidgets('registers the token after sign-in; a rotated token replaces it', (tester) async {
      final registered = <Map<String, dynamic>>[];
      final deleted = <String>[];
      final push = FakePushMessaging();
      final api = await signedInApi({...courseRoutes(), ...pushRoutes(registered, deleted)});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(registered, [
        {'token': token1, 'platform': 'ios'},
      ]);
      expect(push.permissionRequests, 1);
      expect(c.read(pushServiceProvider).registeredToken, token1);

      push.refresh.add('fcm-token-cccccccccccccccccccc');
      await tester.pumpAndSettle();
      expect(registered.last['token'], 'fcm-token-cccccccccccccccccccc');
      expect(deleted, [token1]); // the old one leaves the account
      expect(c.read(pushServiceProvider).registeredToken, 'fcm-token-cccccccccccccccccccc');
    });

    testWidgets('sign-out removes the token from the account before the session ends', (tester) async {
      final registered = <Map<String, dynamic>>[];
      final deleted = <String>[];
      final push = FakePushMessaging();
      final api = await signedInApi({...courseRoutes(), ...pushRoutes(registered, deleted)});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(registered, hasLength(1));

      final done = c.read(sessionProvider).logout();
      await tester.pumpAndSettle();
      await done;
      expect(deleted, [token1]);
      expect(push.deletedTokens, 1);
      expect((await SharedPreferences.getInstance()).getString(pushRegistrationKey.physical), isNull);
      final order = [for (final r in api.requests) '${r.method} ${r.path}'];
      expect(order.indexOf('DELETE /me/push-tokens/$token1'), lessThan(order.indexOf('POST /auth/logout')));
      // The DELETE still carried the session.
      expect(api.calls('DELETE', '/me/push-tokens/$token1').single.headers['Authorization'], 'Bearer at');
      expect(currentPath(c), startsWith('/login'));
    });

    testWidgets('the session ends without a sign-out: the device token is dropped so the old account stops reaching it', (tester) async {
      final registered = <Map<String, dynamic>>[];
      final deleted = <String>[];
      final push = FakePushMessaging();
      final api = await signedInApi({...courseRoutes(), ...pushRoutes(registered, deleted)});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(registered, hasLength(1));

      c.read(sessionEndedProvider.notifier).signal();
      await tester.pumpAndSettle();
      expect(currentPath(c), startsWith('/login'));
      expect(deleted, isEmpty); // no session left to call the API with
      expect(push.deletedTokens, 1); // FCM then reports it UNREGISTERED and the backend drops the row
      expect(c.read(pushServiceProvider).registeredToken, isNull);
    });

    testWidgets('no token yet (iOS before APNs, offline): registered when the app comes back', (tester) async {
      final registered = <Map<String, dynamic>>[];
      final push = FakePushMessaging(token: null);
      final api = await signedInApi({...courseRoutes(), ...pushRoutes(registered, [])});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(registered, isEmpty);
      expect(c.read(pushServiceProvider).registeredToken, isNull);

      push.token = token1;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(registered, [
        {'token': token1, 'platform': 'ios'},
      ]);
      expect(push.permissionRequests, 1); // asked once, not on every resume

      // Already registered: a later resume sends nothing.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(registered, hasLength(1));
    });

    testWidgets('a failed registration is tried again on a resume, at most once a minute', (tester) async {
      var now = DateTime(2026, 11, 21, 9);
      final api = await signedInApi({
        ...courseRoutes(),
        'PUT /me/push-tokens/$token1': (o) async => FakeResponse.error(500, 'server.error'),
      });
      await bootApp(
        tester,
        api,
        extra: [
          pushMessagingProvider.overrideWithValue(FakePushMessaging(token: token1)),
          clockProvider.overrideWithValue(() => now),
        ],
      );
      Future<int> triesAfterResume() async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        return api.calls('PUT', '/me/push-tokens/$token1').length;
      }

      expect(await triesAfterResume(), 1);
      now = now.add(pushRetryAfter);
      expect(await triesAfterResume(), 2);
    });

    testWidgets('signed out: nothing is registered', (tester) async {
      final push = FakePushMessaging();
      final api = FakeApi({});
      await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(api.requests.where((r) => r.path.startsWith('/me/push-tokens')), isEmpty);
    });

    testWidgets('Firebase not configured: the app runs normally without push', (tester) async {
      final push = FakePushMessaging(available: false);
      final api = await signedInApi(courseRoutes());
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(api.requests.where((r) => r.path.startsWith('/me/push-tokens')), isEmpty);
      expect(c.read(pushServiceProvider).available, isFalse);
      expect(currentPath(c), '/home');
    });
  });

  group('deep links', () {
    testWidgets('tapping a notification in the background opens its route', (tester) async {
      final push = FakePushMessaging();
      final api = await signedInApi({...courseRoutes(), ...announcementListRoutes(), ...pushRoutes([], [])});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(currentPath(c), '/home');

      push.opened.add(announcementPush());
      await tester.pumpAndSettle();
      expect(currentPath(c), '/courses/c1/announcements');
      expect(find.byKey(const ValueKey('ann-empty')), findsOneWidget);
    });

    testWidgets('cold start from a notification lands on its route after the session bootstrap', (tester) async {
      final push = FakePushMessaging(initial: announcementPush());
      final api = await signedInApi({...courseRoutes(), ...announcementListRoutes(), ...pushRoutes([], [])});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(currentPath(c), '/courses/c1/announcements');
    });

    testWidgets('cold start while signed out: login first, then the route', (tester) async {
      final push = FakePushMessaging(initial: announcementPush());
      final api = FakeApi({});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(currentPath(c), '/login?from=${Uri.encodeComponent('/courses/c1/announcements')}');
    });

    testWidgets('another host is ignored; a page this version does not know asks for an update', (tester) async {
      final push = FakePushMessaging();
      final api = await signedInApi({...courseRoutes(), ...pushRoutes([], [])});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      push.opened.add(announcementPush(route: 'https://evil.example/courses/c1'));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/home');
      push.opened.add(announcementPush(route: '/new-things/1'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('update-needed')), findsOneWidget);
    });

    testWidgets('foreground message: a snack bar whose action opens the route', (tester) async {
      final push = FakePushMessaging();
      final api = await signedInApi({...courseRoutes(), ...announcementListRoutes(), ...pushRoutes([], [])});
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      push.foreground.add(announcementPush());
      await tester.pumpAndSettle();
      expect(find.text('微積分\n新公告：期中考延期'), findsOneWidget);
      expect(find.text('查看'), findsOneWidget);
      await tester.tap(find.text('查看'));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/courses/c1/announcements');
    });

    testWidgets('foreground message of a kind turned off in settings shows nothing', (tester) async {
      final push = FakePushMessaging();
      final me = {
        ...meJson(),
        'notify_prefs': {'announcement': false, 'activity_open': true},
      };
      final api = await signedInApi({...courseRoutes(), ...pushRoutes([], [])}, me: me);
      await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      push.foreground.add(announcementPush());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('push-foreground')), findsNothing);
    });
  });
}
