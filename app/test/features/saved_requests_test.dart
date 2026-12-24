import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/network/providers.dart';
import 'package:unicou_app/core/realtime/course_changed.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/alerts/alerts_repository.dart';
import 'package:unicou_app/features/roster/tas_repository.dart';

import '../helpers/activity_fixtures.dart';
import '../helpers/attendance_fixtures.dart';
import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';
import 'alerts/alerts_test.dart' as alerts;
import 'announcements/announcements_live_test.dart' show ann;
import 'assignments/assignments_test.dart' show hwJson;
import 'discussions/discussions_live_test.dart' show message, reply, topic;
import 'exam/exam_fixtures.dart';
import 'roster/groups_test.dart' as g;
import 'roster/tas_test.dart' show tasRoutes;

/// Requests the App does NOT send because it already has the answer, each beside the case where it still must ask. The counts are
/// pinned: one more is a Worker invocation and its queries for nothing.
Finder key(String k) => find.byKey(ValueKey(k));

const ticket = {
  'ticket': 't',
  'expires_in': 60,
  'protocols': ['unicou.v1', 'ticket.t'],
};

/// The course as its page opens it: with a ticket and the tab counts.
Map<String, dynamic> openedCourse({int discussions = 0, String role = 'owner'}) => {
  ...courseDetail(role: role),
  'live_ticket': ticket,
  'badges': {'announcements': 0, 'assignments': null, 'discussions': discussions},
};

/// Hints wait here as they do for real (0..2 s), so what a waiting read adds up to shows.
void useSpread() {
  final saved = liveChangedDelay;
  liveChangedDelay = () => const Duration(seconds: 1);
  addTearDown(() => liveChangedDelay = saved);
}

void hint(FakeApi api, String scope, {String? id}) =>
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': scope, 'id': ?id});

Future<void> settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String k) async {
  await tester.ensureVisible(key(k));
  await tester.tap(key(k));
  await tester.pumpAndSettle();
}

Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  group('pages under the one on screen', () {
    Future<FakeApi> examApi() => signedInApi({
      ...activityRoutes(list: [activityRow()]),
      'GET /courses/c1': (o) async => json(openedCourse()),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
      'GET /activities/q1/responses': (o) async =>
          json({'source': 'd1', 'phase': 'closed', 'anonymous': false, 'results': <Object>[], 'next_cursor': null}),
    });

    testWidgets('grading opened from the address inside the App: one read of the activity, none of the bank; back reads those', (
      tester,
    ) async {
      final api = await examApi();
      final c = await bootApp(tester, api, location: '/courses/c1/announcements', size: const Size(1280, 900));
      final before = api.requests.length;
      c.read(routerProvider).go('/courses/c1/activities/q1/grading');
      await tester.pumpAndSettle();
      expect(find.text('批改 · 期中考'), findsOneWidget);
      expect([for (final r in api.requests.skip(before)) '${r.method} ${r.path}']..sort(), [
        'GET /activities/q1',
        'GET /activities/q1/exam-stats',
        'GET /activities/q1/responses',
      ]);
      await back(tester);
      expect(topPath(c), '/courses/c1/activities/q1');
      expect(api.calls('GET', '/activities/q1'), hasLength(2));
      expect(api.calls('GET', '/courses/c1/activities'), isEmpty);
      await back(tester);
      expect(key('activity-q1'), findsOneWidget);
      expect(api.calls('GET', '/courses/c1/activities'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('from grading to another tab and on to the statistics: still nothing for the pages underneath', (tester) async {
      final api = await examApi();
      final c = await bootApp(tester, api, location: '/courses/c1/announcements', size: const Size(1280, 900));
      Future<List<String>> go(String path) async {
        final before = api.requests.length;
        c.read(routerProvider).go('/courses/c1/$path');
        await tester.pumpAndSettle();
        return [for (final r in api.requests.skip(before)) '${r.method} ${r.path}']..sort();
      }

      await go('activities/q1/grading');
      await go('announcements');
      expect(await go('activities/q1/exam-stats'), ['GET /activities/q1', 'GET /activities/q1/exam-stats']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a back swipe shows the page underneath while the finger is still down', (tester) async {
      final api = await examApi();
      final c = await bootApp(tester, api, location: '/courses/c1/announcements');
      c.read(routerProvider).go('/courses/c1/activities/q1/grading');
      await tester.pumpAndSettle();
      expect(api.calls('GET', '/activities/q1'), hasLength(1));
      final finger = await tester.startGesture(const Offset(5, 400));
      await finger.moveBy(const Offset(60, 0));
      await tester.pump();
      await finger.moveBy(const Offset(120, 0));
      await pumpFrames(tester);
      expect(topPath(c), '/courses/c1/activities/q1/grading');
      expect(api.calls('GET', '/activities/q1'), hasLength(2));
      await finger.up();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('grading as the first page: the course brings the ticket, and the course list below is not read', (tester) async {
      final api = await examApi();
      await bootApp(tester, api, location: '/courses/c1/activities/q1/grading', size: const Size(1280, 900));
      expect(api.calls('GET', '/courses/c1'), hasLength(1));
      expect(api.calls('POST', '/courses/c1/live/ticket'), isEmpty);
      expect(api.calls('GET', '/courses'), isEmpty);
      expect(api.live.connections, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a course page leaves the list below unread until it is shown', (tester) async {
      final api = await signedInApi(courseRoutes(list: [courseSummary('c1', '微積分')]));
      final c = await bootApp(tester, api, location: '/courses/c1/announcements');
      expect(api.calls('GET', '/courses'), isEmpty);
      c.read(routerProvider).go('/courses');
      await tester.pumpAndSettle();
      expect(find.text('微積分'), findsWidgets);
      expect(api.calls('GET', '/courses'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('home → account → home by address keeps the personal socket: one ticket, one connection', (tester) async {
    final api = await signedInApi({...courseRoutes(), 'POST /me/live/ticket': (o) async => json(ticket)});
    final c = await bootApp(tester, api, location: '/home');
    final tickets = api.calls('POST', '/me/live/ticket').length;
    final sockets = api.live.connections.length;
    c.read(routerProvider).go('/me');
    await tester.pumpAndSettle();
    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/me/live/ticket'), hasLength(tickets));
    expect(api.live.connections, hasLength(sockets));
    await tester.pumpWidget(const SizedBox());
  });

  group('back from a question', () {
    Future<FakeApi> bank(WidgetTester tester, {bool connect = true, List<Map<String, dynamic>>? list}) async {
      final api = await signedInApi({
        ...activityRoutes(list: list ?? [activityRow()]),
        'DELETE /activities/q1': (o) async => const FakeResponse(204),
      });
      await bootApp(tester, api, location: '/courses/c1/activities');
      if (connect) await connectLive(tester, api);
      return api;
    }

    int reads(FakeApi api) => api.calls('GET', '/courses/c1/activities').length;

    testWidgets('nothing changed: the list is not read again', (tester) async {
      final api = await bank(tester);
      await tapKey(tester, 'activity-q1');
      await back(tester);
      await settle(tester);
      expect(reads(api), 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no open channel, nobody would have said: read again', (tester) async {
      final api = await bank(tester, connect: false);
      await tapKey(tester, 'activity-q1');
      await back(tester);
      expect(reads(api), 2);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a running question may have new answers: read again', (tester) async {
      final api = await bank(tester, list: [activityRow(status: 'open')]);
      await tapKey(tester, 'activity-q1');
      await back(tester);
      expect(reads(api), 2);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('someone changed the bank meanwhile: one read, not one for the return and one for the hint', (tester) async {
      useSpread();
      final api = await bank(tester);
      await tapKey(tester, 'activity-q1');
      hint(api, 'activities', id: 'q9');
      await tester.pumpAndSettle();
      await back(tester);
      await settle(tester);
      expect(reads(api), 2);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a co-teacher reset a question while an editor covered the bank: the list is read on the way back', (tester) async {
    final api = await signedInApi(activityRoutes(list: [activityRow()]));
    await bootApp(tester, api, location: '/courses/c1/activities');
    await connectLive(tester, api);
    await tapKey(tester, 'activity-q1');
    api.live.last.push('activity.reset', seq: 2, data: {'activity_id': 'q9', 'run_no': 2});
    await tester.pumpAndSettle();
    await back(tester);
    expect(api.calls('GET', '/courses/c1/activities'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('signing out on the account page closes the personal socket at once', (tester) async {
    final api = await signedInApi({...courseRoutes(), 'POST /me/live/ticket': (o) async => json(ticket)});
    final c = await bootApp(tester, api, location: '/home');
    c.read(routerProvider).go('/me');
    await tester.pumpAndSettle();
    final socket = api.live.last;
    expect(socket.closedByClient, isFalse);
    api.onSessionEnded!();
    await pumpFrames(tester);
    expect(socket.closedByClient, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  group('groups', () {
    Future<FakeApi> groups(WidgetTester tester, {void Function(FakeApi)? onCreate}) async {
      late final FakeApi api;
      api = await signedInApi({
        ...courseRoutes(),
        'GET /courses/c1/groups': (o) async => json(g.staffGroups()),
        'POST /courses/c1/groups': (o) async {
          onCreate?.call(api);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return json(g.group('g3', '第 03 組', []), 201);
        },
      });
      await bootApp(tester, api, location: '/courses/c1/roster/groups', size: const Size(1280, 900));
      await connectLive(tester, api);
      return api;
    }

    int reads(FakeApi api) => api.calls('GET', '/courses/c1/groups').length;

    testWidgets('one roster write that sends both hints is one read; a later hint is another', (tester) async {
      var n = 0;
      final saved = liveChangedDelay;
      liveChangedDelay = () => Duration(milliseconds: 300 + 400 * n++);
      addTearDown(() => liveChangedDelay = saved);
      final api = await groups(tester);
      hint(api, 'roster');
      hint(api, 'groups');
      await settle(tester);
      expect(reads(api), 2);
      hint(api, 'groups');
      await settle(tester);
      expect(reads(api), 3);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('adding a group: the hint of the own write is covered by the read after it', (tester) async {
      useSpread();
      final api = await groups(tester, onCreate: (api) => hint(api, 'groups'));
      await tapKey(tester, 'add-group');
      await tester.tap(key('group-name-save'));
      await settle(tester);
      expect(api.calls('POST', '/courses/c1/groups'), hasLength(1));
      expect(reads(api), 2);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('the first student joins an empty course: event and hint are one read of the course', (tester) async {
    useSpread();
    final api = await signedInApi(courseRoutes(detail: {...courseDetail(), 'student_count': 0}));
    await bootApp(tester, api, location: '/courses/c1/announcements');
    await connectLive(tester, api);
    final before = api.calls('GET', '/courses/c1').length;
    api.live.last.push('roster.changed', seq: 2);
    await tester.pump(const Duration(milliseconds: 20));
    hint(api, 'roster');
    await settle(tester);
    expect(api.calls('GET', '/courses/c1'), hasLength(before + 1));
    await tester.pumpWidget(const SizedBox());
  });

  group('discussions', () {
    Future<(FakeApi, ProviderContainer)> open(WidgetTester tester, {int unseen = 0, String at = 'announcements'}) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /courses/c1': (o) async => json(openedCourse(discussions: unseen)),
        'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0}),
        'GET /courses/c1/discussions': (o) async => json({
          'results': [topic('d1')],
          'next_cursor': null,
        }),
        'POST /courses/c1/discussions': (o) async => json({...topic('d2'), 'title': '新主題'}, 201),
        'GET /discussions/d1': (o) async => json(topic('d1')),
        'PUT /courses/c1/discussions/seen': (o) async => const FakeResponse(204),
        'GET /courses/c1/messages': (o) async => json({
          'open': true,
          'results': [
            {
              'student': {'id': 's1', 'display_name': '小明'},
              'last': message('m1', '老師好', sender: 's1', fromStudent: true),
              'awaiting_reply': true,
            },
          ],
        }),
        'GET /courses/c1/messages/s1': (o) async => json({
          'open': true,
          'student': {'id': 's1', 'display_name': '小明'},
          'messages': [message('m1', '老師好', sender: 's1', fromStudent: true)],
        }),
        'POST /courses/c1/messages/s1': (o) async => json(message('m2', '你好', sender: 'u1'), 201),
      });
      final c = await bootApp(tester, api, location: '/courses/c1/$at');
      await connectLive(tester, api);
      return (api, c);
    }

    int marks(FakeApi api) => api.calls('PUT', '/courses/c1/discussions/seen').length;

    Future<void> go(WidgetTester tester, ProviderContainer c, String tab) async {
      c.read(routerProvider).go('/courses/c1/$tab');
      await tester.pumpAndSettle();
    }

    testWidgets('nothing unseen: nothing is marked', (tester) async {
      final (api, c) = await open(tester);
      await go(tester, c, 'discussions');
      expect(marks(api), 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('unseen posts are marked', (tester) async {
      final (api, c) = await open(tester, unseen: 2);
      await go(tester, c, 'discussions');
      expect(marks(api), 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a post that came after the counts is marked; so is everything when the channel had a gap', (tester) async {
      final (api, c) = await open(tester);
      api.live.last.push(
        'discussion.changed',
        data: {
          'course_id': 'c1',
          'id': 'd1',
          'op': 'reply_add',
          'updated_at': 5,
          'author_id': 'x9',
          'replies': [reply('r1', '好')],
        },
      );
      await tester.pumpAndSettle();
      await go(tester, c, 'discussions');
      expect(marks(api), 1);
      await tester.pumpWidget(const SizedBox());

      final (gap, c2) = await open(tester);
      gap.live.last.serverClose(1006);
      await tester.pump(const Duration(milliseconds: 50));
      await go(tester, c2, 'discussions');
      expect(marks(gap), 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('opening a topic and coming back reads no list', (tester) async {
      final (api, _) = await open(tester, at: 'discussions');
      await tapKey(tester, 'disc-d1');
      expect(api.calls('GET', '/discussions/d1'), hasLength(1));
      await back(tester);
      expect(api.calls('GET', '/courses/c1/discussions'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a reply written on the topic page: the list is read again', (tester) async {
      final (api, c) = await open(tester, at: 'discussions');
      api.routes['POST /discussions/d1/replies'] = (o) async => json(reply('r2', '嗨'), 201);
      await tapKey(tester, 'disc-d1');
      unawaited(c.read(apiClientProvider).dio.post<Object?>('/discussions/d1/replies'));
      await tester.pumpAndSettle();
      await back(tester);
      expect(api.calls('GET', '/courses/c1/discussions'), hasLength(2));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('own topic from another device while a topic is open: the list is read on the way back', (tester) async {
      final (api, _) = await open(tester, at: 'discussions');
      await tapKey(tester, 'disc-d1');
      api.live.last.push('discussion.changed', data: {'course_id': 'c1', 'id': 'd7', 'op': 'topic_create', 'author_id': 'u1'});
      await tester.pumpAndSettle();
      await back(tester);
      expect(api.calls('GET', '/courses/c1/discussions'), hasLength(2));
      await tester.pumpWidget(const SizedBox());
    });

    for (final connected in [true, false]) {
      testWidgets('a new topic, channel ${connected ? 'open: put in from its answer' : 'down: the list is read'}', (tester) async {
        final (api, _) = await open(tester, at: 'discussions');
        if (!connected) {
          api.live.last.serverClose(1006);
          await pumpFrames(tester);
        }
        await tapKey(tester, 'disc-new');
        await tester.enterText(find.byType(EditableText).at(0), '新主題');
        await tester.enterText(find.byType(EditableText).at(1), '內容');
        await tester.pump();
        await tapKey(tester, 'disc-save');
        expect(api.calls('POST', '/courses/c1/discussions'), hasLength(1));
        expect(api.calls('GET', '/courses/c1/discussions'), hasLength(connected ? 1 : 2));
        if (connected) expect(key('disc-d2'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a sent message with the channel down reads the thread', (tester) async {
      final (api, _) = await open(tester, at: 'discussions/messages/s1');
      api.live.last.serverClose(1006);
      await pumpFrames(tester);
      await tester.enterText(find.byType(EditableText).last, '你好');
      await tester.pump();
      await tapKey(tester, 'msg-send');
      expect(api.calls('GET', '/courses/c1/messages/s1'), hasLength(2));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a sent message is taken from its answer: the thread is not read again', (tester) async {
      final (api, _) = await open(tester, at: 'discussions/messages/s1');
      await tester.enterText(find.byType(EditableText).last, '你好');
      await tester.pump();
      await tapKey(tester, 'msg-send');
      expect(api.calls('POST', '/courses/c1/messages/s1'), hasLength(1));
      expect(find.text('你好'), findsOneWidget);
      expect(api.calls('GET', '/courses/c1/messages/s1'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('reading an announcement: its row turns read without reading the list again', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      'GET /courses/c1/announcements': (o) async => json({
        'results': [ann('n1', read: false)],
        'next_cursor': null,
        'unread_count': 1,
      }),
      'GET /announcements/n1': (o) async => json(ann('n1', read: false)),
      'PUT /announcements/n1/read': (o) async => const FakeResponse(204),
    }, me: meJson(id: 's1', role: 'student', name: '小明'));
    await bootApp(tester, api, location: '/courses/c1/announcements');
    await connectLive(tester, api);
    expect(key('ann-read-all'), findsOneWidget);
    await tester.tap(find.text('期中考延期'));
    await tester.pumpAndSettle();
    expect(api.calls('PUT', '/announcements/n1/read'), hasLength(1));
    await back(tester);
    expect(key('ann-read-all'), findsNothing);
    expect(api.calls('GET', '/courses/c1/announcements'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('back before the read mark is answered: the row turns read when it is', (tester) async {
    final gate = Completer<void>();
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      'GET /courses/c1/announcements': (o) async => json({
        'results': [ann('n1', read: false)],
        'next_cursor': null,
        'unread_count': 1,
      }),
      'GET /announcements/n1': (o) async => json(ann('n1', read: false)),
      'PUT /announcements/n1/read': (o) async {
        await gate.future;
        return const FakeResponse(204);
      },
    }, me: meJson(id: 's1', role: 'student', name: '小明'));
    await bootApp(tester, api, location: '/courses/c1/announcements');
    await connectLive(tester, api);
    expect(key('ann-unread-n1'), findsOneWidget);
    await tester.tap(find.text('期中考延期'));
    await tester.pumpAndSettle();
    await back(tester);
    expect(key('ann-unread-n1'), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(key('ann-unread-n1'), findsNothing);
    expect(api.calls('GET', '/courses/c1/announcements'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('attendance records: a hint about another sheet reads nothing, one about this sheet does', (tester) async {
    final api = await signedInApi(
      attendanceRoutes(
        history: [sheetJson(id: 'a1')],
        records: [recordJson('u1')],
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/attendance/a1', size: const Size(1280, 900));
    await connectLive(tester, api);
    int reads() => api.calls('GET', '/attendance/a1/records').length;
    expect(reads(), 1);
    hint(api, 'attendance', id: 'a2');
    await settle(tester);
    expect(reads(), 1);
    hint(api, 'attendance', id: 'a1');
    await settle(tester);
    expect(reads(), 2);
    hint(api, 'attendance');
    await settle(tester);
    expect(reads(), 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('exam statistics: a grade reads the numbers only, a change of the exam its settings too', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(1280, 2000));
    await connectLive(tester, api);
    (int, int) reads() => (api.calls('GET', '/activities/q1/exam-stats').length, api.calls('GET', '/activities/q1').length);
    expect(reads(), (1, 1));
    hint(api, 'exam_grading', id: 'q1');
    await settle(tester);
    expect(reads(), (2, 1));
    await tester.pump(const Duration(seconds: 11));
    hint(api, 'exams', id: 'q1');
    await settle(tester);
    expect(reads(), (3, 2));
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('course settings: closing the form without saving reads nothing', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses/c1/settings', size: const Size(1280, 900));
    final before = api.calls('GET', '/courses/c1').length + api.calls('GET', '/courses').length;
    await tapKey(tester, 'edit-course');
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1').length + api.calls('GET', '/courses').length, before);
    await tester.pumpWidget(const SizedBox());
  });

  group('the hint of an own change waits while the page reads again: covered; a later one reads', () {
    Future<void> check(WidgetTester tester, FakeApi api, String path, String scope, Future<void> Function() readAgain) async {
      int reads() => api.calls('GET', path).length;
      final first = reads();
      hint(api, scope);
      await tester.pump(const Duration(milliseconds: 20));
      await readAgain();
      await settle(tester);
      expect(reads(), first + 1);
      hint(api, scope);
      await settle(tester);
      expect(reads(), first + 2);
      await tester.pumpWidget(const SizedBox());
    }

    testWidgets('teachers and TAs', (tester) async {
      useSpread();
      final api = await signedInApi(tasRoutes([]));
      final c = await bootApp(tester, api, location: '/courses/c1/roster/tas');
      await connectLive(tester, api);
      await check(tester, api, '/courses/c1/staff', 'roster', () async => c.invalidate(staffProvider('c1')));
    });

    testWidgets('alerts', (tester) async {
      useSpread();
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /courses/c1/alerts': (o) async => json(alerts.listJson([alerts.alertJson()])),
      });
      final c = await bootApp(tester, api, location: '/courses/c1/stats/alerts');
      await connectLive(tester, api);
      await check(tester, api, '/courses/c1/alerts', 'alerts', () async => c.invalidate(alertListProvider('c1')));
    });

    testWidgets('slides', (tester) async {
      useSpread();
      final api = await signedInApi({
        ...activityRoutes(),
        'GET /courses/c1/slides': (o) async => json({
          'results': [
            {'id': 'd1', 'title': '第三週', 'page_count': 1, 'bytes': 9, 'ready': true, 'created_at': 1},
          ],
          'used_bytes': 9,
          'quota_bytes': 1000,
        }),
        'DELETE /courses/c1/slides/d1': (o) async => const FakeResponse(204),
      });
      await bootApp(
        tester,
        api,
        location: '/courses/c1/live/slides',
        size: const Size(1280, 900),
        config: const AppConfig(webAuthMode: 'cookie', slidesEnabled: true),
      );
      await connectLive(tester, api);
      await check(tester, api, '/courses/c1/slides', 'slides', () async {
        await tester.tap(key('slides-delete-d1'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(key('confirm-ok'));
        await tester.pump(const Duration(milliseconds: 20));
      });
    });
  });

  group('assignments', () {
    Future<FakeApi> open(WidgetTester tester, {bool connect = true}) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /courses/c1/assignments': (o) async => json({
          'results': [hwJson('h1')],
          'next_cursor': null,
        }),
        'GET /assignments/h1': (o) async => json(hwJson('h1')),
        'GET /assignments/h1/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      });
      await bootApp(tester, api, location: '/courses/c1/assignments');
      if (connect) await connectLive(tester, api);
      return api;
    }

    int reads(FakeApi api) => api.calls('GET', '/courses/c1/assignments').length;

    for (final connect in [true, false]) {
      testWidgets('back from one, channel ${connect ? 'open: not read again' : 'down: read again'}', (tester) async {
        final api = await open(tester, connect: connect);
        final first = reads(api);
        await tester.tap(find.text(hwJson('h1')['title']! as String));
        await tester.pumpAndSettle();
        await back(tester);
        expect(reads(api), first + (connect ? 0 : 1));
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('an own new one from another device is read on the way back', (tester) async {
      final api = await open(tester);
      await tester.tap(find.text(hwJson('h1')['title']! as String));
      await tester.pumpAndSettle();
      api.live.last.push('assignment.changed', data: {'course_id': 'c1', 'id': 'h7', 'op': 'create', 'author_id': 'u1'});
      await tester.pumpAndSettle();
      await back(tester);
      expect(reads(api), 2);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an event without its row and the hint of the same write share one read', (tester) async {
      var n = 0;
      final saved = liveChangedDelay;
      liveChangedDelay = () => Duration(milliseconds: 300 + 400 * n++);
      addTearDown(() => liveChangedDelay = saved);
      final api = await open(tester);
      api.live.last.push('assignment.changed', data: {'course_id': 'c1', 'id': 'h1', 'op': 'update', 'rev': 9, 'updated_at': 9});
      hint(api, 'assignments', id: 'h1');
      await settle(tester);
      expect(reads(api), 2);
      hint(api, 'assignments', id: 'h1');
      await settle(tester);
      expect(reads(api), 3);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('feedback first: two scopes of one write are one read, another assignment none', (tester) async {
    var n = 0;
    final saved = liveChangedDelay;
    liveChangedDelay = () => Duration(milliseconds: 300 + 400 * n++);
    addTearDown(() => liveChangedDelay = saved);
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /assignments/h1/feedback-first': (o) async => json({
        'enabled': false,
        'until': null,
        'allow_revision': false,
        'reminded_at': null,
        'scores_released': false,
        'ungraded': 0,
        'counts': {'students': 0, 'not_opened': 0, 'opened': 0, 'responded': 0, 'to_review': 0},
        'results': <Object>[],
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/assignments/h1/feedback-first');
    await connectLive(tester, api);
    int reads() => api.calls('GET', '/assignments/h1/feedback-first').length;
    expect(reads(), 1);
    hint(api, 'feedback_first', id: 'h1');
    hint(api, 'assignments', id: 'h1');
    await settle(tester);
    expect(reads(), 2);
    hint(api, 'assignments', id: 'h2');
    await settle(tester);
    expect(reads(), 2);
    await tester.pumpWidget(const SizedBox());
  });

  group('attendance', () {
    for (final connect in [true, false]) {
      final what = connect ? 'open' : 'down';
      testWidgets('starting a sheet, channel $what: ${connect ? 'no snapshot is polled' : 'one is'}', (tester) async {
        final api = await signedInApi({
          ...attendanceRoutes(
            history: [sheetJson(id: 'old')],
            records: [recordJson('u1')],
          ),
          'POST /courses/c1/attendance': (o) async => json(sheetJson(status: 'open'), 201),
        });
        await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
        await connectLive(tester, api);
        if (!connect) {
          api.live.last.serverClose(1006);
          await pumpFrames(tester, 2);
        }
        final polls = api.calls('GET', '/courses/c1/live').length;
        await tapKey(tester, 'start-attendance');
        await tester.tap(key('create-attendance'));
        await pumpFrames(tester);
        expect(api.calls('POST', '/courses/c1/attendance'), hasLength(1));
        expect(api.calls('GET', '/courses/c1/live'), hasLength(polls + (connect ? 0 : 1)));
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('back from the schedules, channel $what', (tester) async {
        final api = await signedInApi({
          ...attendanceRoutes(history: [sheetJson(id: 'old')]),
          'GET /courses/c1/attendance-schedules': (o) async => json({'results': <Object>[]}),
        });
        await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
        await connectLive(tester, api);
        int reads() => api.calls('GET', '/courses/c1/attendance').where((r) => r.queryParameters['view'] != 'upcoming').length;
        final first = reads();
        await tapKey(tester, 'attendance-schedules');
        if (!connect) api.live.last.serverClose(1006);
        await pumpFrames(tester, 2);
        await back(tester);
        expect(reads(), first + (connect ? 0 : 1));
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('back to the roster', () {
    for (final connect in [true, false]) {
      testWidgets('from teachers and TAs, channel ${connect ? 'open: not read again' : 'down: read again'}', (tester) async {
        final api = await signedInApi(tasRoutes([]));
        await bootApp(tester, api, location: '/courses/c1/roster');
        if (connect) await connectLive(tester, api);
        await tester.tap(find.text('教師與助教'));
        await tester.pumpAndSettle();
        final first = api.calls('GET', '/courses/c1/members').length;
        await tapKey(tester, 'manage-tas');
        await back(tester);
        expect(api.calls('GET', '/courses/c1/members'), hasLength(first + (connect ? 0 : 1)));
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  for (final settles in [true, false]) {
    testWidgets('retrying a failed close that ${settles ? 'settles' : 'fails again'}: the bank is read once', (tester) async {
      final api = await signedInApi({
        ...activityRoutes(list: [activityRow(status: 'flush_failed')]),
        'POST /activities/q1/close': (o) async => json({'status': settles ? 'closed' : 'flush_failed'}),
      });
      await bootApp(tester, api, location: '/courses/c1/activities', size: const Size(1280, 900));
      await connectLive(tester, api);
      final first = api.calls('GET', '/courses/c1/activities').length;
      await tester.tap(key('retry-settle-q1'));
      await pumpFrames(tester);
      expect(api.calls('POST', '/activities/q1/close'), hasLength(1));
      expect(api.calls('GET', '/courses/c1/activities'), hasLength(first + 1));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
