import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/page_name.dart';
import '../../helpers/ui_finders.dart';

const t0 = 1767225600000; // 2026-01-01

Map<String, Object?> topicJson(String id, {String title = '一分鐘心得', bool open = true, int replies = 0, List<Object> replyList = const []}) =>
    {
      'id': id,
      'course_id': 'c1',
      'title': title,
      'body': '寫下今天學到的一件事',
      'author': {'id': 'u1', 'display_name': '王老師'},
      'replies_open': open,
      'reply_count': replies,
      'last_reply_at': replies > 0 ? t0 : null,
      'created_at': t0,
      'updated_at': t0,
      'edited': false,
      'replies': replyList,
    };

Map<String, Object?> replyJson(String id, String body, {String name = '小明', bool mine = false, String? studentNo}) => {
  'id': id,
  'body': body,
  'created_at': t0,
  'author': {'id': 'x-$id', 'display_name': name, 'staff': false, 'student_no': ?studentNo},
  'mine': mine,
};

Future<FakeApi> studentApi(Routes routes) => signedInApi({
  ...courseRoutes(detail: courseDetail(role: 'student')),
  'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0}),
  ...routes,
}, me: meJson(id: 's1', role: 'student', name: '小明'));

Future<FakeApi> staffApi(Routes routes) => signedInApi({
  ...courseRoutes(),
  'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0}),
  ...routes,
});

Finder key(String k) => find.byKey(ValueKey(k));

void main() {
  group('topics (S-FBK-03)', () {
    for (final (size, width) in const [(Size(1920, 1080), 992.0), (Size(1000, 844), 752.0), (Size(390, 844), 390.0)]) {
      testWidgets('at ${size.width.toInt()} the topic, its replies and the reply box share one column of $width', (tester) async {
        final api = await studentApi({
          'GET /discussions/d1': (o) async => json(topicJson('d1', replies: 1, replyList: [replyJson('r1', '學到了牛頓定律')])),
        });
        await bootApp(tester, api, location: '/courses/c1/discussions/d1', size: size);
        // At the margin of a desktop window, in the middle of a tablet.
        final left = size.width >= 1200 ? 0.0 : (size.width - width) / 2;
        final right = left + width;
        expect(tester.getTopLeft(key('disc-topic-title')).dx, left + 16);
        final reply = tester.getRect(key('disc-reply-r1'));
        expect((reply.left, reply.right), (left + 16, right - 16));
        expect(tester.getTopLeft(key('disc-reply-input')).dx, left + 16);
        expect(tester.getRect(key('disc-reply-send')).right, closeTo(right - 8, 1));
      });
    }

    testWidgets('one topic: its own title, no 「公開討論」 above it', (tester) async {
      final semantics = tester.ensureSemantics();
      final api = await studentApi({'GET /discussions/d1': (o) async => json(topicJson('d1'))});
      await bootApp(tester, api, location: '/courses/c1/discussions/d1');
      expect(key('disc-topic-title'), findsOneWidget);
      expectNamedNotShown(tester, '公開討論');
      semantics.dispose();
    });

    testWidgets('a student reads a topic and replies; the list shows the reply count', (tester) async {
      var replies = [replyJson('r1', '學到了牛頓定律')];
      final api = await studentApi({
        'GET /courses/c1/discussions': (o) async => json({
          'results': [topicJson('d1', replies: replies.length)],
          'next_cursor': null,
        }),
        'GET /discussions/d1': (o) async => json(topicJson('d1', replies: replies.length, replyList: replies)),
        'POST /discussions/d1/replies': (o) async {
          final r = replyJson('r2', bodyOf(o)['body'] as String, mine: true);
          replies = [...replies, r];
          return json(r, 201);
        },
      });
      await bootApp(tester, api, location: '/courses/c1/discussions');
      expect(key('disc-new'), findsNothing); // staff only
      expect(find.textContaining('1 則留言'), findsOneWidget);

      await tester.tap(key('disc-d1'));
      await tester.pumpAndSettle();
      expect(key('disc-topic-title'), findsOneWidget);
      expect(find.text('學到了牛頓定律'), findsOneWidget);
      expect(key('disc-menu'), findsNothing);

      await tester.enterText(key('disc-reply-input'), '我也學到了');
      await tester.tap(key('disc-reply-send'));
      await tester.pumpAndSettle();
      expect(bodyOf(api.calls('POST', '/discussions/d1/replies').single), {'body': '我也學到了'});
      expect(find.text('我也學到了'), findsOneWidget);
      expect(key('disc-reply-delete-r2'), findsOneWidget); // own reply
      expect(key('disc-reply-delete-r1'), findsNothing);

      await tester.tap(find.byType(UBackButton).last);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 則留言'), findsOneWidget);
    });

    testWidgets('a reply that is not taken: the message floats above the reply box, which keeps the text', (tester) async {
      final api = await studentApi({
        'GET /discussions/d1': (o) async => json(topicJson('d1')),
        'POST /discussions/d1/replies': (o) async => FakeResponse.error(500, 'server.error'),
      });
      await bootApp(tester, api, location: '/courses/c1/discussions/d1');
      await tester.enterText(key('disc-reply-input'), '我也學到了');
      await tester.tap(key('disc-reply-send'));
      await tester.pumpAndSettle();
      final card = tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice)));
      expect(card.bottom, lessThanOrEqualTo(tester.getRect(key('disc-reply-input')).top));
      expect(find.text('我也學到了'), findsOneWidget);
    });

    testWidgets('a closed topic has no reply box for students', (tester) async {
      final api = await studentApi({'GET /discussions/d1': (o) async => json(topicJson('d1', open: false))});
      await bootApp(tester, api, location: '/courses/c1/discussions/d1');
      expect(key('disc-reply-input'), findsNothing);
      expect(find.text('這個主題已關閉留言'), findsOneWidget);
    });

    testWidgets('staff open a topic from the dialog', (tester) async {
      Map<String, dynamic>? created;
      final api = await staffApi({
        'GET /courses/c1/discussions': (o) async => json({
          'results': [if (created != null) topicJson('d2', title: '期中回顧')],
          'next_cursor': null,
        }),
        'POST /courses/c1/discussions': (o) async {
          created = bodyOf(o);
          return json(topicJson('d2', title: '期中回顧'), 201);
        },
      });
      await bootApp(tester, api, location: '/courses/c1/discussions');
      expect(key('disc-empty'), findsOneWidget);
      await tester.tap(key('disc-empty-new'));
      await tester.pumpAndSettle();
      await tester.enterText(key('disc-title'), '期中回顧');
      await tester.enterText(key('disc-body'), '說說你的準備方式');
      await tester.pumpAndSettle();
      await tester.tap(key('disc-save'));
      await tester.pumpAndSettle();
      expect(created, {'title': '期中回顧', 'body': '說說你的準備方式'});
      expect(key('disc-d2'), findsOneWidget);
    });

    testWidgets('staff close replies from the head menu and see student numbers', (tester) async {
      var open = true;
      final api = await staffApi({
        'GET /discussions/d1': (o) async => json(
          topicJson(
            'd1',
            open: open,
            replyList: [replyJson('r1', '心得', studentNo: 'B1234')],
          ),
        ),
        'PATCH /discussions/d1': (o) async {
          open = bodyOf(o)['replies_open'] as bool;
          return json(topicJson('d1', open: open));
        },
      });
      await bootApp(tester, api, location: '/courses/c1/discussions/d1');
      expect(find.text('小明 · B1234'), findsOneWidget);
      expect(key('disc-reply-delete-r1'), findsOneWidget);
      await tester.tap(key('disc-menu'));
      await tester.pumpAndSettle();
      await tester.tap(key('disc-toggle-replies'));
      await tester.pumpAndSettle();
      expect(bodyOf(api.calls('PATCH', '/discussions/d1').single), {'replies_open': false});
      expect(find.text('已關閉留言'), findsOneWidget);
      // Staff may still reply to a closed topic.
      expect(key('disc-reply-input'), findsOneWidget);
    });
  });

  group('undo a deletion', () {
    testWidgets('a reply, then the topic itself', (tester) async {
      var replies = [replyJson('r1', '心得')];
      var topics = [topicJson('d1')];
      final api = await staffApi({
        'GET /courses/c1/discussions': (o) async => json({'results': topics, 'next_cursor': null}),
        'GET /discussions/d1': (o) async => json(topicJson('d1', replyList: replies)),
        'DELETE /discussions/d1/replies/r1': (o) async {
          replies = [];
          return const FakeResponse(204);
        },
        'POST /discussions/d1/replies/r1/restore': (o) async {
          replies = [replyJson('r1', '心得')];
          return json(replies.single);
        },
        'DELETE /discussions/d1': (o) async {
          topics = [];
          return const FakeResponse(204);
        },
        'POST /discussions/d1/restore': (o) async {
          topics = [topicJson('d1')];
          return json(topics.single);
        },
      });
      await bootApp(tester, api, location: '/courses/c1/discussions');
      await tester.tap(find.text('一分鐘心得'));
      await tester.pumpAndSettle();
      await tester.tap(key('disc-reply-delete-r1'));
      await tester.pumpAndSettle();
      await tester.tap(key('confirm-ok'));
      await tester.pumpAndSettle();
      expect(find.text('心得'), findsNothing);
      await tester.tap(find.text('復原'));
      await tester.pumpAndSettle();
      expect(find.text('心得'), findsOneWidget);

      await tester.tap(key('disc-menu'));
      await tester.pumpAndSettle();
      await tester.tap(key('disc-delete'));
      await tester.pumpAndSettle();
      await tester.tap(key('confirm-ok'));
      await tester.pumpAndSettle();
      expect(find.text('一分鐘心得'), findsNothing);
      await tester.tap(find.text('復原'));
      await tester.pumpAndSettle();
      expect(find.text('一分鐘心得'), findsOneWidget);
    });
  });

  group('messages to the teacher', () {
    Map<String, Object?> thread({required bool open, List<Object> messages = const []}) => {
      'open': open,
      'student': {'id': 's1', 'display_name': '小明', 'student_no': 'B1234', 'seat_no': 1},
      'messages': messages,
    };

    testWidgets('a student sees messages are off until the teacher opens them', (tester) async {
      final api = await studentApi({'GET /courses/c1/messages/s1': (o) async => json(thread(open: false))});
      await bootApp(tester, api, location: '/courses/c1/discussions');
      await tester.tap(key('disc-tab-messages'));
      await tester.pumpAndSettle();
      expect(key('msg-closed'), findsOneWidget);
      expect(find.textContaining('私訊功能關閉中'), findsOneWidget);
      expect(key('msg-input'), findsNothing);
    });

    testWidgets('a student writes to the teacher once messages are open', (tester) async {
      final sent = <Object>[];
      final api = await studentApi({
        'GET /courses/c1/messages/s1': (o) async => json(thread(open: true, messages: sent)),
        'POST /courses/c1/messages/s1': (o) async {
          final m = {
            'id': 'm${sent.length}',
            'body': bodyOf(o)['body'],
            'created_at': t0,
            'from_student': true,
            'sender': {'id': 's1', 'display_name': '小明'},
            'mine': true,
          };
          sent.add(m);
          return json(m, 201);
        },
      });
      await bootApp(tester, api, location: '/courses/c1/discussions');
      await tester.tap(key('disc-tab-messages'));
      await tester.pumpAndSettle();
      await tester.enterText(key('msg-input'), '老師，作業第三題看不懂');
      await tester.tap(key('msg-send'));
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/courses/c1/messages/s1'), hasLength(1));
      expect(find.text('老師，作業第三題看不懂'), findsOneWidget);
    });

    testWidgets('staff turn messages on, see who awaits a reply, and answer', (tester) async {
      var open = false;
      final api = await staffApi({
        'GET /courses/c1/messages': (o) async => json({
          'open': open,
          'threads': [
            {
              'student': {'id': 's1', 'display_name': '小明', 'student_no': 'B1234', 'seat_no': 1},
              'last': {'body': '作業看不懂', 'from_student': true, 'created_at': t0},
              'count': 1,
              'awaiting_reply': true,
            },
          ],
        }),
        'PUT /courses/c1/messages/open': (o) async {
          open = bodyOf(o)['open'] as bool;
          return json({'open': open});
        },
        'GET /courses/c1/messages/s1': (o) async => json(thread(open: open)),
        'POST /courses/c1/messages/s1': (o) async => json({
          'id': 'm1',
          'body': bodyOf(o)['body'],
          'created_at': t0,
          'from_student': false,
          'sender': {'id': 'u1', 'display_name': '王老師'},
          'mine': true,
        }, 201),
      });
      await bootApp(tester, api, location: '/courses/c1/discussions');
      expect(find.text('學生私訊'), findsOneWidget);
      await tester.tap(key('disc-tab-messages'));
      await tester.pumpAndSettle();
      expect(find.textContaining('待回覆'), findsOneWidget);

      await tester.tap(key('msg-open'));
      await tester.pumpAndSettle();
      expect(bodyOf(api.calls('PUT', '/courses/c1/messages/open').single), {'open': true});

      await tester.tap(key('msg-thread-s1'));
      await tester.pumpAndSettle();
      expect(find.text('小明 · B1234'), findsOneWidget);
      await tester.enterText(key('msg-input'), '下課來找我');
      await tester.tap(key('msg-send'));
      await tester.pumpAndSettle();
      expect(bodyOf(api.calls('POST', '/courses/c1/messages/s1').single), {'body': '下課來找我'});
    });
  });
}
