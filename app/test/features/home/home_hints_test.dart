import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/home/home_hints.dart';
import 'package:unicou_app/features/home/home_live.dart';
import 'package:unicou_app/features/home/home_repository.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'home_fixtures.dart';

Map<String, Object?> hint(
  String kind,
  String id, {
  String courseId = 'c1',
  int n = 1,
  String op = 'create',
  Map<String, Object?> more = const {},
}) => {'course_id': courseId, 'course_title': '微積分', 'kind': kind, 'op': op, 'n': n, 'id': id, ...more};

Future<(FakeApi, FakeLiveConnection, ProviderContainer)> boot(
  WidgetTester tester,
  Map<String, dynamic> home, {
  Routes extra = const {},
}) async {
  final api = await signedInApi({
    ...courseRoutes(
      list: [courseSummary('c1', '微積分', role: 'student', ownerName: '王老師')],
    ),
    'GET /me/home': (o) async => json(home),
    'POST /me/live/ticket': (o) async => json({
      'ticket': 't',
      'expires_in': 60,
      'protocols': ['unicou.v1', 'ticket.t'],
    }),
    ...extra,
  });
  final c = await bootApp(tester, api, location: '/home');
  await tester.pump();
  final conn = api.live.last;
  conn.open();
  await tester.pump();
  conn.push('snapshot');
  await tester.pump(const Duration(seconds: 1));
  return (api, conn, c);
}

void main() {
  group('HomeHint.parseAll', () {
    test('keeps well-formed hints, skips garbage and kinds this App does not know', () {
      final hints = HomeHint.parseAll({
        'hints': [
          hint('announcement', 'a1', n: 3, more: {'title': '期中考', 'published_at': 5}),
          hint('mystery', 'x'),
          {'kind': 'message'},
          'oops',
          hint('discussion', 't1', n: 0),
        ],
      });
      expect(hints.map((h) => (h.kind, h.id, h.n)), [('announcement', 'a1', 3), ('discussion', 't1', 1)]);
      expect(hints.first.title, '期中考');
      expect(HomeHint.parseAll(null), isEmpty);
      expect(HomeHint.parseAll({'hints': 'x'}), isEmpty);
    });
  });

  group('courseNewProvider', () {
    test('counts hints per course and kind; the server counts replace the announcements; zero leaves no entry', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(courseNewProvider.notifier);
      n.hint(HomeHint(courseId: 'c1', kind: 'announcement', op: 'create', id: 'a', n: 2));
      n.hint(HomeHint(courseId: 'c1', kind: 'message', op: 'create', id: 'm'));
      n.hint(HomeHint(courseId: 'c2', kind: 'discussion', op: 'create', id: 't', n: 4));
      n.hint(HomeHint(courseId: 'c2', kind: 'assignment', op: 'create', id: 'h')); // Home's to-do rows count these, not this
      expect(c.read(courseNewProvider)['c1'], const CourseNew(announcements: 2, messages: 1));
      expect(c.read(courseNewProvider)['c2'], const CourseNew(discussions: 4));
      // The server's answer is the truth for announcements (the hints are in it or older); messages and discussions stay.
      n.reconcile({'c1': 5});
      expect(c.read(courseNewProvider)['c1'], const CourseNew(announcements: 5, messages: 1));
      expect(c.read(courseNewProvider)['c2'], const CourseNew(discussions: 4));
      n.reconcile({});
      n.clearMessages('c1');
      expect(c.read(courseNewProvider).containsKey('c1'), isFalse);
      n.setDiscussions('c2', 0);
      expect(c.read(courseNewProvider), isEmpty);
    });
  });

  testWidgets('home.hint: no request; Home and the course list update from the hint; the label names the parts', (tester) async {
    final handle = tester.ensureSemantics();
    final now = DateTime.utc(2026, 11, 23, 2, 30).millisecondsSinceEpoch;
    final (api, conn, c) = await boot(tester, homeJson(serverNow: now, courseUnread: {'c1': 1}, unread: 1, announcements: [ann('old')]));
    final before = api.calls('GET', '/me/home').length;
    final all = api.calls('GET', '/courses').length;

    conn.push(
      'home.hint',
      data: {
        'hints': [
          hint('announcement', 'a9', n: 2, more: {'title': '教室改到 B2', 'published_at': now}),
          hint('message', 'm1', more: {'student_id': 'me'}),
          hint('assignment', 'h1', more: {'title': '作業二', 'due_at': now + 86400000}),
        ],
      },
    );
    await tester.pump();
    final summary = c.read(homeProvider).requireValue;
    expect(summary.announcements.first.title, '教室改到 B2'); // the row, from the hint's own title, unread first
    expect(summary.announcements.first.isRead, isFalse);
    expect(summary.todo.map((t) => t.title), ['作業二']); // the to-do row
    expect(c.read(homeProvider).requireValue.unreadCount, 3);

    // A new due date changes the row Home has; for an assignment it has no row for, nothing is added.
    conn.push(
      'home.hint',
      data: {
        'hints': [
          hint('assignment', 'h1', op: 'due', more: {'due_at': now + 2 * 86400000}),
          hint('assignment', 'ghost', op: 'due', more: {'title': '沒有這列', 'due_at': 1}),
        ],
      },
    );
    await tester.pump();
    expect(c.read(homeProvider).requireValue.todo.map((t) => (t.assignmentId, t.dueAt)), [('h1', now + 2 * 86400000)]);

    // The course list: 1 (server) + 2 (hint) announcements, 1 message, 1 assignment to hand in.
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    final badge = find.byKey(const ValueKey('course-new-c1'));
    expect(badge, findsOneWidget);
    expect(find.descendant(of: badge, matching: find.text('5')), findsOneWidget);
    expect(find.bySemanticsLabel('3 則新公告、1 則新私訊、1 項待交作業'), findsOneWidget);

    // Nothing above read anything for Home (the list itself is a read of its own, not a hint's).
    expect(api.calls('GET', '/me/home').length, before);
    expect(api.calls('GET', '/courses').length, all + 1);
    handle.dispose();
  });

  testWidgets('a type or a hint this App does not know is ignored: no request, nothing changes', (tester) async {
    final (api, conn, c) = await boot(tester, homeJson(unread: 0));
    final before = api.requests.length;
    final home = c.read(homeProvider).requireValue;
    conn
      ..push('home.future', data: {'anything': 1})
      ..push(
        'home.hint',
        data: {
          'hints': [hint('mystery', 'x')],
        },
      )
      ..push('home.hint', data: {'oops': true});
    await tester.pump(homeNudgeDebounce + homeNudgeSpread + const Duration(milliseconds: 5));
    await tester.pumpAndSettle();
    expect(api.requests.length, before);
    expect(identical(c.read(homeProvider).requireValue, home), isTrue);
    expect(c.read(courseNewProvider), isEmpty);
  });

  testWidgets('a reconnect reads Home ONCE and the server counts replace what the hints counted', (tester) async {
    var unread = <String, int>{};
    final (api, conn, c) = await boot(
      tester,
      homeJson(courseUnread: {}),
      extra: {'GET /me/home': (o) async => json(homeJson(courseUnread: unread))},
    );
    conn.push(
      'home.hint',
      data: {
        'hints': [hint('announcement', 'a1', n: 4), hint('discussion', 't1', n: 2)],
      },
    );
    await tester.pump();
    expect(c.read(courseNewProvider)['c1'], const CourseNew(announcements: 4, discussions: 2));
    final before = api.calls('GET', '/me/home').length;

    // The socket comes back: one spread read of Home; meanwhile the server says 1 announcement is unread.
    unread = {'c1': 1};
    conn.push('snapshot');
    await tester.pump(homeNudgeDebounce + homeNudgeSpread + const Duration(milliseconds: 5));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/me/home').length, before + 1);
    expect(c.read(courseNewProvider)['c1'], const CourseNew(announcements: 1, discussions: 2));
  });
}
