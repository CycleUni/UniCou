import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/live_controller.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const t0 = 1767225600000;

Map<String, Object?> ann(String id, {String title = '期中考延期', bool read = true, int rev = 0, int updated = t0, String author = 'u1'}) => {
  'id': id,
  'course_id': 'c1',
  'title': title,
  'body': '期中考改到下週二',
  'author': {'id': author, 'display_name': '王老師'},
  'published_at': t0,
  'updated_at': updated,
  'edited': updated > t0,
  'is_read': read,
  'attachments': <Object>[],
};

Map<String, Object?> data(
  String id,
  String op, {
  int rev = 0,
  Map<String, Object?>? item,
  String author = 'u1',
  int updated = t0,
  String? title,
}) => {
  'course_id': 'c1',
  'id': id,
  'op': op,
  'rev': rev,
  'updated_at': updated,
  'author_id': author,
  'title': ?title,
  if (item != null) 'item': {...item}..remove('is_read'),
};

Finder key(String k) => find.byKey(ValueKey(k));

Future<FakeApi> boot(WidgetTester tester, {Map<String, Object?>? extra}) async {
  final api = await signedInApi({
    ...courseRoutes(detail: courseDetail(role: 'student')),
    ...liveTicketRoutes(),
    'GET /courses/c1/announcements': (o) async => json({
      'results': [ann('n1')],
      'next_cursor': null,
      'unread_count': 0,
    }),
    'GET /announcements/n1': (o) async => json(ann('n1', title: '已更新（讀取）', updated: t0 + 5)),
  }, me: meJson(id: 's1', role: 'student', name: '小明'));
  await bootApp(tester, api, location: '/courses/c1/announcements');
  await connectLive(tester, api);
  return api;
}

void main() {
  testWidgets('a new announcement: chip and tab badge with no read; the chip puts it on top; still one list read', (tester) async {
    final api = await boot(tester);
    expect(api.calls('GET', '/courses/c1/announcements'), hasLength(1));
    api.live.last.push(
      'announcement.changed',
      data: data(
        'n2',
        'create',
        item: ann('n2', title: '停課通知'),
        title: '停課通知',
      ),
    );
    await tester.pumpAndSettle();
    expect(key('new-content-chip'), findsOneWidget);
    expect(find.text('停課通知'), findsNothing); // the list does not move on its own
    expect(key('nav-badge-公告'), findsOneWidget);
    await tester.tap(key('new-content-chip'));
    await tester.pumpAndSettle();
    expect(key('ann-n2'), findsOneWidget);
    expect(key('new-content-chip'), findsNothing);
    expect(api.calls('GET', '/courses/c1/announcements'), hasLength(1));
    expect(api.calls('GET', '/announcements/n2'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one by this very user is not news; an unknown event type is ignored', (tester) async {
    final api = await boot(tester);
    api.live.last.push(
      'announcement.changed',
      data: data('n3', 'create', item: ann('n3'), author: 's1'),
    );
    api.live.last.push('something.new', data: {'id': 'x', 'op': 'create'});
    await tester.pumpAndSettle();
    expect(key('new-content-chip'), findsNothing);
    expect(key('nav-badge-公告'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an edit with content is applied in place; an old rev is ignored; a delete removes the row', (tester) async {
    final api = await boot(tester);
    api.live.last.push(
      'announcement.changed',
      data: data(
        'n1',
        'update',
        rev: 1,
        item: ann('n1', title: '改成週三', updated: t0 + 10),
        updated: t0 + 10,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('改成週三'), findsOneWidget);
    api.live.last.push(
      'announcement.changed',
      data: data(
        'n1',
        'update',
        rev: 0,
        item: ann('n1', title: '舊的'),
        updated: t0,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('舊的'), findsNothing);
    expect(find.text('改成週三'), findsOneWidget);
    expect(api.calls('GET', '/announcements/n1'), isEmpty);
    api.live.last.push('announcement.changed', data: data('n1', 'delete', rev: 2));
    await tester.pumpAndSettle();
    expect(key('ann-n1'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an edit without content (over the size cap) is read once, after the spread delay', (tester) async {
    final saved = liveFetchDelay;
    liveFetchDelay = () => const Duration(seconds: 2);
    addTearDown(() => liveFetchDelay = saved);
    final api = await boot(tester);
    api.live.last.push(
      'announcement.changed',
      data: data('n1', 'update', rev: 1, updated: t0 + 5, title: '期中考延期'),
    );
    await tester.pump();
    expect(api.calls('GET', '/announcements/n1'), isEmpty);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/announcements/n1'), hasLength(1));
    expect(find.text('已更新（讀取）'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the detail page of a narrow screen follows an edit in place and a delete (with no read for the edit)', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      ...liveTicketRoutes(),
      'GET /announcements/n1': (o) async => json(ann('n1', title: '原標題', read: false)),
      'PUT /announcements/n1/read': (o) async => FakeResponse(204, null),
    }, me: meJson(id: 's1', role: 'student', name: '小明'));
    await bootApp(tester, api, location: '/courses/c1/announcements/n1');
    await connectLive(tester, api);
    expect(find.text('原標題'), findsOneWidget);
    api.live.last.push(
      'announcement.changed',
      data: data(
        'n1',
        'update',
        rev: 1,
        item: ann('n1', title: '新標題', updated: t0 + 9),
        updated: t0 + 9,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('新標題'), findsOneWidget);
    expect(find.text('原標題'), findsNothing);
    expect(api.calls('GET', '/announcements/n1'), hasLength(1));
    // Another announcement's event is none of this page's business.
    api.live.last.push(
      'announcement.changed',
      data: data('n9', 'update', rev: 1, item: ann('n9', title: '別則')),
    );
    await tester.pumpAndSettle();
    expect(find.text('別則'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('after a reconnect the open list is read once more (events are not replayed)', (tester) async {
    final api = await boot(tester);
    expect(api.live.connections, hasLength(1));
    api.live.last.serverClose(1006);
    await tester.pump();
    await tester.pump(dropSpread + const Duration(seconds: 1));
    await tester.pump();
    expect(api.live.connections, hasLength(2));
    api.live.last.open();
    await tester.pump();
    api.live.last.push('snapshot', seq: 5, data: {'server_now': 0, 'attendance': <Object>[], 'activities': <Object>[]});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/announcements'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });
}
