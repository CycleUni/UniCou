import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/storage/local_store.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/features/courses/courses_repository.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../../helpers/app_return.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/saved_pages.dart';

final _at = DateTime.utc(2026, 11, 23, 2, 30);
Finder _key(String k) => find.byKey(ValueKey(k));

/// What an earlier run left: the account and the course c1.
Future<void> _saveCourse(Map<String, dynamic> course) async {
  await savePages(_at);
  await PageCache(const LocalStore(), () => _at).write('u1', CacheEntry.course('c1'), course);
}

Future<Map<String, dynamic>?> _kept() async => (await keptPages(_at)).read('u1', CacheEntry.course('c1'))?.data;

void main() {
  Future<FakeApi> api(Future<FakeResponse> Function(RequestOptions o) course, {Routes more = const {}}) =>
      signedInApi({...courseRoutes(), 'GET /courses/c1': course, ...more}, me: savedMe());

  String title(WidgetTester tester) => tester.widget<Text>(_key('course-title')).data!;
  VoidCallback? pressed(WidgetTester tester, String key) =>
      tester.widget<UButton>(find.descendant(of: _key(key), matching: find.byType(UButton), matchRoot: true)).onPressed;

  testWidgets('a course opened before shows title and tabs on the first frame, no course-tabs-skeleton', (tester) async {
    await _saveCourse({
      ...courseDetail(title: '舊課名'),
      'meetings': [meetingJson('m1', 1, 1, 2)],
    });
    final answer = Completer<FakeResponse>();
    final a = await api((o) => answer.future);
    var skeleton = false;
    var frames = 0;
    final c = await startOnCopy(
      tester,
      a,
      location: '/courses/c1/hub',
      clock: () => _at,
      // Low enough for the list to scroll.
      size: const Size(390, 560),
      eachFrame: () {
        skeleton |= _key('course-tabs-skeleton').evaluate().isNotEmpty;
        if (_key('course-title').evaluate().isEmpty) return;
        frames++;
        expect(title(tester), '舊課名');
        expect(find.text('學生與成績'), findsWidgets);
      },
    );
    expect(frames, greaterThan(5));
    expect(skeleton, isFalse);
    expect(_key('course-role-badge'), findsOneWidget);
    expect(_key('course-meetings'), findsOneWidget);
    expect(_key('hub-roster'), findsOneWidget, reason: 'the list of pages needs only the role');
    expect(_key('saved-copy-note'), findsNothing);
    expect(c.read(courseProvider('c1')).hasValue, isFalse, reason: 'the copy is only drawn');

    ScrollableState hub() =>
        tester.state<ScrollableState>(find.descendant(of: _key('course-hub'), matching: find.byType(Scrollable)).first);
    final before = hub();
    await tester.drag(_key('course-hub'), const Offset(0, -120));
    await tester.pump();
    final offset = before.position.pixels;
    expect(offset, greaterThan(0));

    answer.complete(json({...courseDetail(title: '新課名'), 'live_ticket': 'secret'}));
    await pumpFrames(tester);
    expect(title(tester), '新課名');
    expect(currentPath(c), '/courses/c1/hub');
    expect(hub(), same(before), reason: 'updated in place');
    expect(hub().position.pixels, offset);
    expect(a.calls('GET', '/courses/c1'), hasLength(1));
    final kept = (await _kept())!;
    expect(kept['title'], '新課名');
    expect(kept.keys, isNot(contains('join_code')));
    expect(kept.keys, isNot(contains('live_ticket')));
  });

  testWidgets('a role that changed since (ta to student) changes the tabs with the answer', (tester) async {
    await _saveCourse(courseDetail(role: 'ta'));
    final answer = Completer<FakeResponse>();
    final c = await startOnCopy(tester, await api((o) => answer.future), location: '/courses/c1/hub', clock: () => _at);
    expect(_key('hub-roster'), findsOneWidget);
    expect(_key('my-group'), findsNothing);
    answer.complete(json(courseDetail(role: 'student')));
    await pumpFrames(tester);
    expect(_key('hub-roster'), findsNothing);
    expect(_key('hub-grades'), findsOneWidget);
    expect(_key('invite-students'), findsNothing);
    expect(_key('my-group'), findsOneWidget);
    expect(currentPath(c), '/courses/c1/hub');
  });

  testWidgets('"staff only" is not said from the copy of a student who may be staff by now', (tester) async {
    await _saveCourse(courseDetail(role: 'student'));
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), location: '/courses/c1/roster', clock: () => _at);
    expect(_key('course-title'), findsOneWidget);
    expect(find.text('僅教師與助教可使用此頁面'), findsNothing);
    expect(_key('skeleton'), findsOneWidget);
    answer.complete(json(courseDetail(role: 'student')));
    await pumpFrames(tester);
    expect(find.text('僅教師與助教可使用此頁面'), findsOneWidget);
  });

  for (final status in [403, 404]) {
    testWidgets('$status removes the copy and shows the error', (tester) async {
      await _saveCourse(courseDetail(title: '舊課名'));
      await startOnCopy(
        tester,
        await api((o) async => FakeResponse.error(status, status == 403 ? 'common.errForbidden' : 'common.errNotFound')),
        location: '/courses/c1/hub',
        clock: () => _at,
      );
      expect(find.byType(ErrorView), findsOneWidget);
      expect(find.text('舊課名'), findsNothing);
      expect(_key('hub-roster'), findsNothing);
      expect(await _kept(), isNull);
    });
  }

  testWidgets('the live channel saying the course is closed to this person removes the copy', (tester) async {
    await _saveCourse(courseDetail());
    await startOnCopy(
      tester,
      await api(
        (o) async => json(courseDetail()),
        more: {'POST /courses/c1/live/ticket': (o) async => FakeResponse.error(403, 'common.errForbidden')},
      ),
      location: '/courses/c1/hub',
      clock: () => _at,
    );
    await pumpFrames(tester);
    expect(_key('course-forbidden'), findsOneWidget);
    expect(await _kept(), isNull);
  });

  testWidgets('back after 4 minutes: no request; after 6: one read of the open course, the page staying also when it fails', (
    tester,
  ) async {
    var now = _at;
    Completer<FakeResponse>? held;
    final a = await api((o) async => held == null ? json(courseDetail(title: '課名')) : held.future);
    await startOnCopy(tester, a, location: '/courses/c1/settings', clock: () => now);
    await pumpFrames(tester);
    int asked() => a.calls('GET', '/courses/c1').length;
    expect(asked(), 1);
    now = now.add(const Duration(minutes: 4));
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(asked(), 1);

    held = Completer<FakeResponse>();
    now = now.add(const Duration(minutes: 2));
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(asked(), 2);
    expect(title(tester), '課名');
    expect(_key('edit-course'), findsOneWidget);
    expect(_key('skeleton'), findsNothing);
    // Already under way: not asked for again.
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(asked(), 2);
    held.complete(FakeResponse.error(503, 'common.errInternal'));
    await pumpFrames(tester);
    expect(title(tester), '課名');
    expect(_key('edit-course'), findsOneWidget);
    expect(find.byType(ErrorView), findsNothing);

    held = null;
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(asked(), 3, reason: 'a failed read counts as old');
  });

  testWidgets('a first read that failed counts as old: the return reads again at once', (tester) async {
    await _saveCourse(courseDetail(title: '舊課名'));
    var online = false;
    final a = await api((o) async => online ? json(courseDetail(title: '新課名')) : offline(o));
    await startOnCopy(tester, a, location: '/courses/c1/hub', clock: () => _at);
    await pumpFrames(tester);
    expect(title(tester), '舊課名');
    online = true;
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(title(tester), '新課名');
  });

  testWidgets('back after being removed from the course: the refusal shows', (tester) async {
    var now = _at;
    var member = true;
    final a = await api((o) async => member ? json(courseDetail()) : FakeResponse.error(403, 'common.errForbidden'));
    await startOnCopy(tester, a, location: '/courses/c1/hub', clock: () => now);
    await pumpFrames(tester);
    member = false;
    now = now.add(const Duration(minutes: 6));
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(find.byType(ErrorView), findsOneWidget);
    expect(await _kept(), isNull);
  });

  testWidgets('a refusal on screen stays when the next return fails', (tester) async {
    var now = _at;
    var answer = (RequestOptions o) async => json(courseDetail(title: '舊課名'));
    final a = await api((o) => answer(o));
    await startOnCopy(tester, a, location: '/courses/c1/hub', clock: () => now);
    await pumpFrames(tester);
    answer = (o) async => FakeResponse.error(403, 'common.errForbidden');
    now = now.add(const Duration(minutes: 6));
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(find.byType(ErrorView), findsOneWidget);
    answer = (o) async => offline(o);
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(a.calls('GET', '/courses/c1'), hasLength(3));
    expect(find.byType(ErrorView), findsOneWidget);
    expect(find.text('舊課名'), findsNothing);
  });

  testWidgets('a failed re-read stays an error when the next return fails too', (tester) async {
    var online = true;
    final a = await api((o) async => online ? json(courseDetail()) : offline(o));
    final c = await startOnCopy(tester, a, location: '/courses/c1/settings', clock: () => _at);
    await pumpFrames(tester);
    // What a saved edit does.
    online = false;
    c.invalidate(courseProvider('c1'));
    await pumpFrames(tester);
    expect(c.read(courseProvider('c1')).hasError, isTrue);
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(a.calls('GET', '/courses/c1'), hasLength(3));
    expect(c.read(courseProvider('c1')).hasError, isTrue);
  });

  testWidgets('signed out and in again as the same account: a return still reads the course', (tester) async {
    var now = _at;
    final a = await api((o) async => json(courseDetail()));
    final c = await startOnCopy(tester, a, location: '/courses/c1/hub', clock: () => now);
    await pumpFrames(tester);
    final me = c.read(authStateProvider);
    c.read(authStateProvider.notifier).set(const SignedOut());
    await pumpFrames(tester);
    c.read(authStateProvider.notifier).set(me);
    await pumpFrames(tester);
    c.read(routerProvider).go('/courses/c1/hub');
    await pumpFrames(tester);
    final before = a.calls('GET', '/courses/c1').length;
    now = now.add(const Duration(minutes: 6));
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(a.calls('GET', '/courses/c1'), hasLength(before + 1));
  });

  testWidgets('a return reads no course that is not open', (tester) async {
    var now = _at;
    final a = await api((o) async => json(courseDetail()));
    final c = await startOnCopy(tester, a, location: '/courses/c1/hub', clock: () => now);
    await pumpFrames(tester);
    c.read(routerProvider).go('/courses');
    await pumpFrames(tester);
    now = now.add(const Duration(minutes: 6));
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(a.calls('GET', '/courses/c1'), hasLength(1));
  });

  testWidgets('settings wait for the server\'s answer', (tester) async {
    await _saveCourse(courseDetail(title: '舊課名'));
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), location: '/courses/c1/settings', clock: () => _at);
    expect(title(tester), '舊課名');
    expect(_key('edit-course'), findsNothing);
    expect(_key('skeleton'), findsOneWidget);
    answer.complete(json(courseDetail(title: '新課名')));
    await pumpFrames(tester);
    expect(_key('edit-course'), findsOneWidget);
  });

  testWidgets('what writes waits for the answer: inviting, and the pages that open and start things', (tester) async {
    await _saveCourse({...courseDetail(), 'student_count': 0});
    final answer = Completer<FakeResponse>();
    await startOnCopy(
      tester,
      await api((o) => answer.future),
      location: '/courses/c1/attendance',
      clock: () => _at,
      size: const Size(1200, 900),
    );
    expect(pressed(tester, 'invite-students'), isNull);
    expect(_key('start-attendance'), findsNothing);
    // It would say that the join code is off: the copy has none.
    expect(_key('empty-course-banner'), findsNothing);
    answer.complete(json({...courseDetail(), 'student_count': 0}));
    await pumpFrames(tester);
    expect(pressed(tester, 'invite-students'), isNotNull);
    expect(_key('empty-course-banner'), findsOneWidget);
    expect(find.textContaining('ABC123'), findsOneWidget);
  });

  for (final (banner, button, extra) in [
    ('archived-banner', 'banner-unarchive', {'archived_at': 5}),
    ('sample-banner', 'delete-sample', {'is_sample': true, 'is_primary': true}),
  ]) {
    testWidgets('$banner shows from the copy, its button waits for the answer', (tester) async {
      await _saveCourse({...courseDetail(), ...extra});
      final answer = Completer<FakeResponse>();
      await startOnCopy(tester, await api((o) => answer.future), location: '/courses/c1/hub', clock: () => _at);
      expect(_key(banner), findsOneWidget);
      expect(pressed(tester, button), isNull);
      answer.complete(json({...courseDetail(), ...extra}));
      await pumpFrames(tester);
      expect(pressed(tester, button), isNotNull);
    });
  }

  testWidgets('no connection: the copy with its note, until another tab is opened with one', (tester) async {
    await _saveCourse(courseDetail(title: '舊課名'));
    var online = false;
    final a = await api((o) async => online ? json(courseDetail(title: '新課名')) : offline(o));
    await startOnCopy(tester, a, location: '/courses/c1/hub', clock: () => _at.add(const Duration(hours: 1)));
    expect(title(tester), '舊課名');
    expect(find.text('上次更新：10:30'), findsOneWidget);
    expect(_key('hub-roster'), findsOneWidget);
    expect(await _kept(), isNotNull);
    online = true;
    await tester.tap(find.text('公告').first);
    await pumpFrames(tester);
    expect(title(tester), '新課名');
    expect(_key('saved-copy-note'), findsNothing);
  });

  for (final path in ['live', 'attendance', 'activities', 'assignments', 'stats', 'settings']) {
    testWidgets('no connection: $path has a retry instead of loading for ever', (tester) async {
      await _saveCourse(courseDetail());
      await startOnCopy(tester, await api((o) async => offline(o)), location: '/courses/c1/$path', clock: () => _at);
      expect(_key('saved-copy-note'), findsOneWidget);
      expect(find.byType(ErrorView), findsOneWidget);
    });
  }

  testWidgets('no connection: staff are not given a student\'s messages', (tester) async {
    await _saveCourse(courseDetail());
    await startOnCopy(tester, await api((o) async => offline(o)), location: '/courses/c1/discussions', clock: () => _at);
    await tester.tap(_key('disc-tab-messages'));
    await pumpFrames(tester);
    expect(find.byType(ErrorView), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('without a copy the frame loads as before', (tester) async {
    await savePages(_at);
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), location: '/courses/c1/hub', clock: () => _at);
    expect(_key('course-tabs-skeleton'), findsOneWidget);
    expect(title(tester), '');
    answer.complete(json(courseDetail()));
    await pumpFrames(tester);
    expect(_key('course-tabs-skeleton'), findsNothing);
  });

  testWidgets('a course that was left is not kept', (tester) async {
    await _saveCourse(courseDetail(role: 'student'));
    var left = false;
    await startOnCopy(
      tester,
      await api(
        (o) async => left ? offline(o) : json(courseDetail(role: 'student')),
        more: {
          'POST /courses/c1/leave': (o) async {
            left = true;
            return json({});
          },
        },
      ),
      location: '/courses/c1/settings',
      clock: () => _at,
    );
    expect(await _kept(), isNotNull);
    await tester.tap(_key('leave-course'));
    await pumpFrames(tester);
    await tester.tap(find.widgetWithText(UButton, '退出課程').last);
    await pumpFrames(tester);
    expect(left, isTrue);
    expect(await _kept(), isNull);
  });

  testWidgets('a role that changed since (student to ta) changes the tabs with the answer', (tester) async {
    await _saveCourse(courseDetail(role: 'student'));
    final answer = Completer<FakeResponse>();
    final c = await startOnCopy(tester, await api((o) => answer.future), location: '/courses/c1/hub', clock: () => _at);
    expect(_key('hub-grades'), findsOneWidget);
    expect(_key('hub-roster'), findsNothing);
    answer.complete(json(courseDetail(role: 'ta')));
    await pumpFrames(tester);
    expect(_key('hub-roster'), findsOneWidget);
    expect(_key('hub-attendance-mine'), findsNothing);
    expect(_key('my-group'), findsNothing);
    expect(currentPath(c), '/courses/c1/hub');
  });

  testWidgets('the management pages above the frame open only once the server has said who this is', (tester) async {
    await _saveCourse(courseDetail(role: 'ta'));
    final answer = Completer<FakeResponse>();
    final c = await startOnCopy(tester, await api((o) => answer.future), location: '/courses/c1/hub', clock: () => _at);
    for (final entry in ['groups', 'attendance', 'alerts', 'exports']) {
      await tester.ensureVisible(_key('hub-$entry'));
      await tester.tap(_key('hub-$entry'), warnIfMissed: false);
      await pumpFrames(tester);
      expect(topPath(c), '/courses/c1/hub', reason: entry);
    }
    answer.complete(json(courseDetail(role: 'student')));
    await pumpFrames(tester);
    expect(topPath(c), '/courses/c1/hub');
    expect(_key('hub-groups'), findsNothing);
  });

  testWidgets('a TA who still is one opens them after the answer', (tester) async {
    await _saveCourse(courseDetail(role: 'ta'));
    final c = await startOnCopy(
      tester,
      await api((o) async => json(courseDetail(role: 'ta'))),
      location: '/courses/c1/hub',
      clock: () => _at,
    );
    await tester.tap(_key('hub-groups'));
    await pumpFrames(tester);
    expect(topPath(c), '/courses/c1/roster/groups');
  });

  for (final role in ['owner', 'student']) {
    testWidgets('no connection: a pull on the hub reads the course again ($role)', (tester) async {
      await _saveCourse(courseDetail(title: '舊課名', role: role));
      var online = false;
      final a = await api((o) async => online ? json(courseDetail(title: '新課名', role: role)) : offline(o));
      await startOnCopy(tester, a, location: '/courses/c1/hub', clock: () => _at);
      Future<void> pull() async {
        // Below the last entry: the whole page can be pulled, not only the rows.
        await tester.dragFrom(const Offset(195, 690), const Offset(0, 140));
        await pumpFrames(tester, 20);
      }

      final before = a.calls('GET', '/courses/c1').length;
      await pull();
      expect(a.calls('GET', '/courses/c1'), hasLength(before + 1));
      expect(_key('saved-copy-note'), findsOneWidget);
      online = true;
      await pull();
      expect(title(tester), '新課名');
      expect(_key('saved-copy-note'), findsNothing);
    });
  }

  testWidgets('the messages of discussions are named for the role of the copy', (tester) async {
    await _saveCourse(courseDetail());
    await startOnCopy(tester, await api((o) async => offline(o)), location: '/courses/c1/discussions', clock: () => _at);
    expect(find.text('學生私訊'), findsOneWidget);
    expect(find.text('私訊教師'), findsNothing);
  });

  testWidgets('the meeting times that are open follow the answer', (tester) async {
    await _saveCourse({
      ...courseDetail(),
      'meetings': [meetingJson('m1', 1, 1, 2, location: '舊教室')],
    });
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), location: '/courses/c1/hub', clock: () => _at);
    await tester.tap(_key('course-meetings'));
    await pumpFrames(tester);
    expect(find.text('舊教室'), findsOneWidget);
    answer.complete(
      json({
        ...courseDetail(),
        'meetings': [meetingJson('m1', 1, 1, 2, location: '新教室')],
      }),
    );
    await pumpFrames(tester);
    expect(find.text('新教室'), findsOneWidget);
    expect(find.text('舊教室'), findsNothing);
  });

  group('a course this person is out of', () {
    /// Its last read is still on its way while [way] runs, and answers 200 only afterwards.
    Future<(ProviderContainer, FakeApi)> getOut(
      WidgetTester tester, {
      required Map<String, dynamic> course,
      required String location,
      required Future<void> Function() way,
      Routes more = const {},
    }) async {
      await _saveCourse(course);
      Completer<FakeResponse>? late;
      final a = await api((o) => late?.future ?? Future.value(json(course)), more: more);
      final c = await startOnCopy(tester, a, location: location, clock: () => _at, size: const Size(800, 2400));
      expect(await _kept(), isNotNull);
      final reads = a.calls('GET', '/courses/c1').length;
      late = Completer();
      c.invalidate(courseProvider('c1'));
      await pumpFrames(tester);
      expect(a.calls('GET', '/courses/c1'), hasLength(reads + 1));
      await way();
      await pumpFrames(tester);
      expect(await _kept(), isNull);
      late.complete(json(course));
      late = null;
      await pumpFrames(tester);
      expect(await _kept(), isNull, reason: 'the older answer does not bring it back');
      return (c, a);
    }

    testWidgets('deleted', (tester) async {
      await getOut(
        tester,
        course: courseDetail(),
        location: '/courses/c1/settings',
        more: {'DELETE /courses/c1': (o) async => const FakeResponse(204)},
        way: () async {
          await tester.ensureVisible(_key('delete-course'));
          await tester.tap(_key('delete-course'));
          await pumpFrames(tester);
          await tester.enterText(_key('delete-course-name'), '微積分');
          await tester.pump();
          await tester.tap(_key('delete-course-confirm'));
        },
      );
    });

    testWidgets('the sample, deleted', (tester) async {
      await getOut(
        tester,
        course: {...courseDetail(), 'is_sample': true, 'is_primary': true},
        location: '/courses/c1/hub',
        more: {'DELETE /courses/c1/sample': (o) async => const FakeResponse(204)},
        way: () async {
          await tester.tap(_key('delete-sample'));
          await pumpFrames(tester);
          await tester.tap(find.widgetWithText(UButton, '刪除範例').last);
        },
      );
    });

    testWidgets('left by a co-teacher; joined again, it is kept again', (tester) async {
      final (c, a) = await getOut(
        tester,
        course: {...courseDetail(), 'is_primary': false},
        location: '/courses/c1/roster/tas',
        more: {
          'GET /courses/c1/staff': (o) async => json({
            'results': [
              {'user_id': 'u1', 'display_name': '我', 'email': 'me@example.edu', 'level': 'teacher'},
            ],
          }),
          'DELETE /courses/c1/teachers/u1': (o) async => const FakeResponse(204),
          'POST /courses/join': (o) async => json({'course_id': 'c1', 'already_member': false}, 201),
        },
        way: () async {
          await tester.tap(_key('remove-ta-u1'));
          await pumpFrames(tester);
          await tester.tap(find.widgetWithText(UButton, '離開課程').last);
        },
      );
      expect(currentPath(c), '/courses');
      a.routes['GET /courses/c1'] = (o) async => json(courseDetail(title: '回來了', role: 'student'));
      c.read(routerProvider).go('/courses/join?code=ABC123');
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(UButton, '加入'));
      await pumpFrames(tester);
      expect(title(tester), '回來了');
      expect((await _kept())?['title'], '回來了');
    });
  });
}
