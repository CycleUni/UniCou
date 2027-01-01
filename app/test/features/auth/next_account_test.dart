import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/attendance/attendance_console.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/courses/courses_repository.dart';
import 'package:unicou_app/features/friends/friends_repository.dart';
import 'package:unicou_app/features/home/home_repository.dart';
import 'package:unicou_app/features/timetable/calendar_feed.dart';
import 'package:unicou_app/features/timetable/personal_timetable.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/saved_pages.dart';
import '../home/home_fixtures.dart';
import '../timetable/timetable_test.dart' show withMeetings;

final _pages = <ProviderListenable<AsyncValue<Object>>>[
  coursesProvider,
  archivedCoursesProvider,
  personalTimetableProvider,
  homeProvider,
  courseProvider('c1'),
  foldersProvider('c1'),
  friendsProvider,
  calendarFeedProvider,
];

/// One person signs out and another signs in, in the same run of the App: what was read for the first is in memory still.
void main() {
  const names = {'u1': '甲', 'u2': '乙'};
  Map<String, dynamic> me(String id) => {...savedMe(role: id == 'u1' ? 'teacher' : 'student'), 'id': id, 'display_name': names[id]};

  /// The App with u1 signed in. From [Completer] on, what u2 asks for waits; null: u2 has no connection.
  late String who;
  late Future<void> Function(RequestOptions o) reach;

  Future<(ProviderContainer, FakeApi)> start(WidgetTester tester, String location) async {
    who = 'u1';
    reach = (_) async {};
    // Whose answer it is was settled when it was asked.
    Future<FakeResponse> Function(RequestOptions) page(Object Function(String name) body) => (o) async {
      final name = names[who]!;
      await reach(o);
      return json(body(name));
    };
    final a = await signedInApi({
      ...courseRoutes(),
      'GET /me': (o) async => json(me(who)),
      'POST /auth/logout': (o) async => json({'ok': true}),
      'POST /auth/login': (o) async => json({
        'access_token': 'at-$who',
        'refresh_token': 'rt-$who',
        'access_expires_at': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
        'user': me(who),
      }),
      'GET /me/home': page(
        (n) => homeJson(
          serverNow: mondayMorning.millisecondsSinceEpoch,
          todo: [todo('h-$n', title: '$n的作業', courseTitle: '$n的課')],
        ),
      ),
      'GET /courses': page(
        (n) => {
          'results': [
            withMeetings(courseSummary('c1', '$n的課'), [meetingJson('m-$n', 1, 5, 6)]),
          ],
        },
      ),
      'GET /me/timetable': page(
        (n) => {
          'entries': [
            {...meetingJson('p-$n', 1, 7, 7), 'title': '$n的社團'},
          ],
          'has_history': false,
        },
      ),
      'GET /courses/c1/folders': page(
        (n) => {
          'results': [
            {'id': 'f-$n', 'name': '$n的資料夾'},
          ],
        },
      ),
      'GET /me/friends': page(
        (n) => {
          'friends': [
            {'user_id': 'fr-$n', 'display_name': '$n的朋友'},
          ],
        },
      ),
      // The link is a secret: whoever has it reads the person's timetable.
      'GET /me/calendar-feed': page((n) => {'enabled': true, 'url': 'https://example.edu/$n.ics', 'include_assignments': false}),
      'GET /courses/c1': page((n) => courseDetail(title: '$n的課', role: n == '甲' ? 'owner' : 'student')),
    });
    final c = await bootApp(
      tester,
      a,
      location: location,
      size: const Size(390, 1600),
      settle: false,
      extra: [clockProvider.overrideWithValue(() => mondayMorning)],
    );
    return (c, a);
  }

  /// Signs out, and [id] in, back at [location]; [look] at every frame from then on.
  Future<void> signIn(WidgetTester tester, ProviderContainer c, String id, String location, void Function() look) async {
    final session = c.read(sessionProvider);
    unawaited(session.logout());
    await pumpFrames(tester);
    expect(c.read(authStateProvider), isA<SignedOut>());
    who = id;
    unawaited(session.login(email: 'x@example.edu', password: 'x'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (c.read(authStateProvider) is SignedIn) look();
    }
    expect((c.read(authStateProvider) as SignedIn).userId, id);
    c.read(routerProvider).go(location);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      look();
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  final first = find.textContaining('甲的');
  final second = find.textContaining('乙的');

  for (final location in ['/home', '/timetable', '/courses', '/courses/c1/hub', '/courses/c1/attendance']) {
    for (final offlineNow in [false, true]) {
      testWidgets('$location: nothing of the last person ${offlineNow ? 'without a connection' : 'before the answer'}', (tester) async {
        final (c, _) = await start(tester, location);
        expect(first, findsWidgets);
        if (location.endsWith('attendance')) expect(find.byType(AttendanceConsole), findsOneWidget);
        final answer = Completer<void>();
        reach = offlineNow ? (o) async => offline(o) : (_) => answer.future;

        await signIn(tester, c, 'u2', location, () {
          expect(first, findsNothing);
          // u1 owns the course, u2 takes it.
          expect(find.byType(AttendanceConsole), findsNothing);
        });
        expect(second, findsNothing);

        if (!offlineNow) {
          answer.complete();
          await pumpFrames(tester, 20);
          expect(first, findsNothing);
          expect(second, findsWidgets);
        }
        await close(tester);
      });
    }
  }

  for (final offlineNow in [false, true]) {
    testWidgets('code that reads the providers itself gets nothing of the last person, '
        '${offlineNow ? 'without a connection' : 'before the answer'}', (tester) async {
      final (c, _) = await start(tester, '/courses/c1/hub');
      for (final read in _pages) {
        c.listen(read, (_, _) {});
      }
      await pumpFrames(tester);
      expect(c.read(courseProvider('c1')).value?.role, CourseRole.owner);
      expect(c.read(archivedCoursesProvider).value, isNotEmpty);
      expect(c.read(foldersProvider('c1')).value, isNotEmpty);
      expect(c.read(friendsProvider).value?.friends, isNotEmpty);
      expect(c.read(calendarFeedProvider).value?.url, contains('甲'));
      final answer = Completer<void>();
      reach = offlineNow ? (o) async => offline(o) : (_) => answer.future;

      await signIn(tester, c, 'u2', '/home', () {
        for (final read in _pages) {
          expect(c.read(read).hasValue, isFalse, reason: '$read');
        }
        expect(c.read(courseArchivedProvider('c1')), isFalse);
        // A frame of the socket, as Home gets it: what it changes must not be the last person's either.
        c.read(homeProvider.notifier).apply({'op': 'remove', 'id': 'x'});
      });
      if (!offlineNow) {
        answer.complete();
        await pumpFrames(tester, 20);
        expect(c.read(courseProvider('c1')).value?.role, CourseRole.student);
        expect(c.read(coursesProvider).value?.single.title, '乙的課');
        expect(c.read(calendarFeedProvider).value?.url, contains('乙'));
      }
      await close(tester);
    });
  }

  testWidgets('the same person again: what was read stays until the answer', (tester) async {
    final (c, _) = await start(tester, '/home');
    final answer = Completer<void>();
    reach = (_) => answer.future;
    await signIn(tester, c, 'u1', '/home', () => expect(c.read(homeProvider).value, isNotNull));
    expect(first, findsWidgets);
    answer.complete();
    await pumpFrames(tester, 20);
    expect(first, findsWidgets);
    await close(tester);
  });
}
