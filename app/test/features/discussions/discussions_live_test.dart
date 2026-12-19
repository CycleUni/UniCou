import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const t0 = 1767225600000;

Finder key(String k) => find.byKey(ValueKey(k));

Map<String, Object?> topic(String id, {int replies = 0}) => {
  'id': id,
  'course_id': 'c1',
  'title': '一分鐘心得',
  'body': '寫下今天學到的一件事',
  'author': {'id': 'u1', 'display_name': '王老師'},
  'replies_open': true,
  'reply_count': replies,
  'last_reply_at': null,
  'created_at': t0,
  'updated_at': t0,
  'edited': false,
  'replies': <Object>[],
};

Map<String, Object?> reply(String id, String body, {String author = 'x1'}) => {
  'id': id,
  'body': body,
  'created_at': t0,
  'author': {'id': author, 'display_name': '同學', 'staff': false},
};

Map<String, Object?> message(String id, String body, {String sender = 't1', bool fromStudent = false}) => {
  'id': id,
  'body': body,
  'created_at': t0,
  'from_student': fromStudent,
  'sender': {'id': sender, 'display_name': '王老師'},
};

Future<FakeApi> boot(WidgetTester tester, String location, Routes extra) async {
  final api = await signedInApi({
    ...courseRoutes(detail: courseDetail(role: 'student')),
    ...liveTicketRoutes(),
    'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0}),
    ...extra,
  }, me: meJson(id: 's1', role: 'student', name: '小明'));
  await bootApp(tester, api, location: location);
  await connectLive(tester, api);
  return api;
}

void main() {
  testWidgets('a reply pushed to an open topic is appended with no read; a blocked author is left out', (tester) async {
    final api = await boot(tester, '/courses/c1/discussions/d1', {
      'GET /discussions/d1': (o) async => json(topic('d1')),
      'GET /me/blocks': (o) async => json({
        'results': [
          {'user_id': 'bad', 'display_name': '被封鎖'},
        ],
      }),
    });
    expect(api.calls('GET', '/discussions/d1'), hasLength(1));
    api.live.last.push(
      'discussion.changed',
      data: {
        'course_id': 'c1',
        'id': 'd1',
        'op': 'reply_add',
        'updated_at': t0,
        'replies': [reply('r1', '我學到了')],
      },
    );
    api.live.last.push(
      'discussion.changed',
      data: {
        'course_id': 'c1',
        'id': 'd1',
        'op': 'reply_add',
        'updated_at': t0,
        'replies': [reply('r2', '不想看到的話', author: 'bad')],
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('我學到了'), findsOneWidget);
    expect(find.text('不想看到的話'), findsNothing);
    expect(api.calls('GET', '/discussions/d1'), hasLength(1));
    // Another topic's reply is not for this page.
    api.live.last.push(
      'discussion.changed',
      data: {
        'course_id': 'c1',
        'id': 'other',
        'op': 'reply_add',
        'updated_at': t0,
        'replies': [reply('r3', '別的主題')],
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('別的主題'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a student\'s thread: the teacher\'s message arrives with no read; another student\'s is not heard', (tester) async {
    final api = await boot(tester, '/courses/c1/discussions', {
      'GET /courses/c1/discussions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      'GET /courses/c1/messages/s1': (o) async => json({
        'open': true,
        'student': {'id': 's1', 'display_name': '小明'},
        'messages': [message('m0', '你好', sender: 's1', fromStudent: true)],
      }),
    });
    await tester.tap(key('disc-tab-messages'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/messages/s1'), hasLength(1));
    api.live.last.push(
      'message.changed',
      data: {'course_id': 'c1', 'id': 'm1', 'student_id': 's1', 'op': 'send', 'updated_at': t0, 'item': message('m1', '收到，下週三來找我')},
    );
    api.live.last.push(
      'message.changed',
      data: {
        'course_id': 'c1',
        'id': 'm2',
        'student_id': 's9',
        'op': 'send',
        'updated_at': t0,
        'item': message('m2', '別人的私訊', sender: 's9', fromStudent: true),
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('收到，下週三來找我'), findsOneWidget);
    expect(find.text('別人的私訊'), findsNothing);
    expect(api.calls('GET', '/courses/c1/messages/s1'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new topic is offered by a chip; its reply count and edits fold into the list in place', (tester) async {
    final api = await boot(tester, '/courses/c1/discussions', {
      'GET /courses/c1/discussions': (o) async => json({
        'results': [topic('d1', replies: 1)],
        'next_cursor': null,
      }),
    });
    expect(find.textContaining('1 則回覆'), findsOneWidget);
    api.live.last.push(
      'discussion.changed',
      data: {
        'course_id': 'c1',
        'id': 'd1',
        'op': 'reply_add',
        'updated_at': t0,
        'replies': [reply('r1', 'x')],
      },
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('2 則回覆'), findsOneWidget);
    api.live.last.push(
      'discussion.changed',
      data: {
        'course_id': 'c1',
        'id': 'd2',
        'op': 'topic_create',
        'updated_at': t0,
        'author_id': 'u1',
        'item': {...topic('d2'), 'title': '新主題'},
      },
    );
    await tester.pumpAndSettle();
    expect(key('new-content-chip'), findsOneWidget);
    expect(find.text('新主題'), findsNothing);
    await tester.tap(key('new-content-chip'));
    await tester.pumpAndSettle();
    expect(find.text('新主題'), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/discussions'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });
}
