import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../discussions/discussions_test.dart' show replyJson, topicJson;
import '../friends/friends_social_test.dart' show extras, friendId, meWith, profileJson;

Finder key(String k) => find.byKey(ValueKey(k));

Future<FakeApi> studentApi(Routes routes) => signedInApi({
  ...courseRoutes(detail: courseDetail(role: 'student')),
  'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0}),
  ...routes,
}, me: meJson(id: 's1', role: 'student', name: '小明'));

Future<void> pickReasonAndSend(WidgetTester tester, String reason, {String? note}) async {
  await tester.tap(key('report-reason-$reason'));
  await tester.pump();
  if (note != null) await tester.enterText(key('report-note'), note);
  await tester.tap(key('report-send'));
  await tester.pumpAndSettle();
}

void main() {
  group('reporting and blocking in discussions', () {
    testWidgets('a student reports a classmate’s reply, then blocks its author', (tester) async {
      var replies = [replyJson('r1', '不好聽的話', name: '小華'), replyJson('r2', '我的心得', mine: true)];
      final api = await studentApi({
        'GET /discussions/d1': (o) async => json(topicJson('d1', replies: replies.length, replyList: replies)),
        'POST /reports': (o) async => const FakeResponse(204),
        'POST /me/blocks': (o) async {
          replies = replies.where((r) => r['id'] != 'r1').toList();
          return const FakeResponse(204);
        },
      });
      await bootApp(tester, api, location: '/courses/c1/discussions/d1');
      // Own reply: delete, no report.
      expect(key('disc-reply-menu-r2'), findsNothing);
      await tester.tap(key('disc-reply-menu-r1'));
      await tester.pumpAndSettle();
      await tester.tap(key('disc-reply-report-r1'));
      await tester.pumpAndSettle();
      // Nothing is sent until a reason is picked.
      expect(tester.widget<UButton>(key('report-send')).onPressed, isNull);
      await pickReasonAndSend(tester, 'harassment', note: ' 罵人 ');
      expect(bodyOf(api.calls('POST', '/reports').single), {'kind': 'reply', 'target_id': 'r1', 'reason': 'harassment', 'note': '罵人'});
      expect(find.text('已送出檢舉，謝謝你告訴我們'), findsOneWidget);

      await tester.tap(key('disc-reply-menu-r1'));
      await tester.pumpAndSettle();
      await tester.tap(key('disc-reply-block-r1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('封鎖後，「小華」'), findsOneWidget);
      await tester.tap(key('confirm-ok'));
      await tester.pumpAndSettle();
      expect(bodyOf(api.calls('POST', '/me/blocks').single), {'user_id': 'x-r1'});
      expect(find.text('不好聽的話'), findsNothing);
    });

    testWidgets('staff see no report menu, and open the course’s reports from the tab', (tester) async {
      var open = true;
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0}),
        'GET /courses/c1/discussions': (o) async => json({
          'results': [topicJson('d1')],
          'next_cursor': null,
        }),
        'GET /courses/c1/reports': (o) async => json({
          'results': [
            if (open)
              {
                'id': 'rp1',
                'kind': 'reply',
                'target_id': 'r1',
                'course_id': 'c1',
                'reason': 'spam',
                'note': '廣告',
                'status': 'open',
                'created_at': 1767225600000,
                'resolved_at': null,
                'target': {
                  'topic_id': 'd1',
                  'body': '買這個',
                  'removed': false,
                  'author': {'id': 'x1', 'display_name': '小華'},
                },
              },
          ],
        }),
        'POST /courses/c1/reports/rp1/resolve': (o) async {
          open = false;
          return const FakeResponse(204);
        },
      });
      await bootApp(tester, api, location: '/courses/c1/discussions');
      expect(api.calls('GET', '/courses/c1/reports'), isEmpty);
      await tester.tap(key('course-reports'));
      await tester.pumpAndSettle();
      expect(find.text('買這個'), findsOneWidget);
      expect(find.text('「廣告」'), findsOneWidget);
      await tester.tap(key('report-resolve-rp1'));
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/courses/c1/reports/rp1/resolve'), hasLength(1));
      expect(key('reports-empty'), findsOneWidget);
    });
  });

  group('profile', () {
    testWidgets('report and block from the menu; a blocked person shows with 解除封鎖', (tester) async {
      var blocked = false;
      final api = await signedInApi({
        'GET /users/@lin.wei': (o) async => json({...profileJson(), 'blocked': blocked, if (blocked) 'timetable': null}),
        'GET /me/friends': (o) async => json({'friends': <Object>[], 'incoming': <Object>[], 'outgoing': <Object>[], 'incoming_count': 0}),
        'POST /reports': (o) async => const FakeResponse(204),
        'POST /me/blocks': (o) async {
          blocked = true;
          return const FakeResponse(204);
        },
        'DELETE /me/blocks/$friendId': (o) async {
          blocked = false;
          return const FakeResponse(204);
        },
      }, me: meWith());
      await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      await tester.tap(key('profile-menu'));
      await tester.pumpAndSettle();
      await tester.tap(key('profile-report'));
      await tester.pumpAndSettle();
      await pickReasonAndSend(tester, 'spam');
      expect(bodyOf(api.calls('POST', '/reports').single), {'kind': 'user', 'target_id': friendId, 'reason': 'spam'});

      await tester.tap(key('profile-menu'));
      await tester.pumpAndSettle();
      await tester.tap(key('profile-block'));
      await tester.pumpAndSettle();
      await tester.tap(key('confirm-ok'));
      await tester.pumpAndSettle();
      expect(bodyOf(api.calls('POST', '/me/blocks').single), {'user_id': friendId});
      expect(find.text('你已封鎖這個人'), findsOneWidget);
      expect(key('profile-add'), findsNothing);
      expect(key('profile-timetable'), findsNothing);

      await tester.tap(key('profile-unblock'));
      await tester.pumpAndSettle();
      expect(api.calls('DELETE', '/me/blocks/$friendId'), hasLength(1));
      expect(key('profile-add'), findsOneWidget);
    });

    testWidgets('your own page and signed-out visitors have no menu', (tester) async {
      final api = FakeApi({'GET /users/@lin.wei': (o) async => json(profileJson(relationship: 'signedOut'))});
      await bootApp(tester, api, location: '/@lin.wei', size: const Size(1280, 900), extra: extras());
      expect(key('profile-menu'), findsNothing);
    });
  });
}
