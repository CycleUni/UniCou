import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/courses/courses_repository.dart';
import 'package:unicou_app/features/home/home_page.dart';
import 'package:unicou_app/features/home/home_repository.dart';
import 'package:unicou_app/features/home/home_widgets.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/saved_pages.dart';
import '../timetable/timetable_test.dart' show withMeetings;
import 'home_fixtures.dart';

final _ms = mondayMorning.millisecondsSinceEpoch;
Finder _key(String k) => find.byKey(ValueKey(k));

/// Monday's class and Tuesday's.
final _courses = [
  withMeetings(courseSummary('c1', '微積分', role: 'student'), [meetingJson('m1', 1, 5, 6)]),
  withMeetings(courseSummary('c2', '線性代數', role: 'student'), [meetingJson('m2', 2, 2, 3)]),
];

Map<String, dynamic> _saved({List<Object>? todos}) => homeJson(
  serverNow: _ms,
  live: [live('at1', kind: 'attendance', title: '第 12 週點名')],
  today: [today('m1', 5, 6, '13:20', '15:10')],
  todo: todos ?? [todo('h1', title: '舊作業')],
  announcements: [ann('n1')],
  unread: 1,
);

Future<void> _pull(WidgetTester tester) async {
  await tester.drag(find.byType(ListView).first, const Offset(0, 300));
  await tester.pumpAndSettle();
}

void main() {
  /// Home answers what [answer] completes with.
  Future<FakeApi> api(Future<FakeResponse> Function(RequestOptions o) home) =>
      signedInApi({...courseRoutes(), 'GET /me/home': home}, me: savedMe());

  testWidgets("Home shows the copy on the first frame, no HomeSkeleton, then the server's rows", (tester) async {
    await savePages(mondayMorning, home: _saved(), courses: _courses, classes: const []);
    final answer = Completer<FakeResponse>();
    final a = await api((o) => answer.future);
    var skeleton = false;
    final c = await startOnCopy(
      tester,
      a,
      clock: () => mondayMorning,
      eachFrame: () => skeleton |= find.byType(HomeSkeleton).evaluate().isNotEmpty,
    );
    expect(skeleton, isFalse);
    expect(find.text('舊作業'), findsOneWidget);
    expect(_key('home-today-m1'), findsOneWidget);
    expect(_key('saved-copy-note'), findsNothing, reason: 'the server may still answer');
    // What the server said is still to come.
    expect(c.read(homeProvider).hasValue, isFalse);
    expect(c.read(knownCoursesProvider), isNull);
    expect(a.calls('GET', '/me/home'), hasLength(1));
    expect([...a.calls('GET', '/courses'), ...a.calls('GET', '/me/timetable')], isEmpty, reason: 'the copy asks for nothing');

    answer.complete(
      json(
        homeJson(
          serverNow: _ms,
          live: [live('q1', title: '新題目')],
          todo: [todo('h2', title: '新作業')],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('舊作業'), findsNothing);
    expect(find.text('新作業'), findsOneWidget);
    expect(find.text('新題目'), findsOneWidget);
    expect(_key('home-today-empty'), findsOneWidget);
  });

  testWidgets("Home saved on Monday and opened on Tuesday lists Tuesday's classes", (tester) async {
    await savePages(
      mondayMorning,
      home: _saved(),
      courses: _courses,
      classes: [
        {...meetingJson('p1', 2, 7, 7), 'title': '社團'},
        {...meetingJson('p2', 1, 7, 7), 'title': '週一家教'},
      ],
    );
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), clock: () => mondayMorning.add(const Duration(days: 1)));
    expect(_key('home-today-m2'), findsOneWidget);
    expect(_key('home-today-p1'), findsOneWidget);
    expect(_key('home-today-m1'), findsNothing);
    expect(_key('home-today-p2'), findsNothing);
    expect(find.text('11月24日 週二'), findsOneWidget);
    answer.complete(json(homeJson()));
    await tester.pumpAndSettle();
  });

  testWidgets('an attendance sheet open when the copy was made is not shown until the server answers', (tester) async {
    await savePages(mondayMorning, home: _saved(), courses: _courses, classes: const []);
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), clock: () => mondayMorning);
    expect(_key('home-live'), findsNothing);
    expect(find.text('第 12 週點名'), findsNothing);
    answer.complete(json(_saved()));
    await tester.pumpAndSettle();
    expect(find.text('第 12 週點名'), findsOneWidget);
  });

  testWidgets('no connection: the note shows the time, and pull to refresh reads again', (tester) async {
    await savePages(mondayMorning, home: _saved(), courses: _courses, classes: const []);
    var online = false;
    final a = await api(
      (o) async => online
          ? json(
              homeJson(
                serverNow: _ms,
                todo: [todo('h2', title: '新作業')],
              ),
            )
          : offline(o),
    );
    await startOnCopy(tester, a, clock: () => mondayMorning.add(const Duration(hours: 1)));
    expect(find.text('上次更新：10:30'), findsOneWidget);
    expect(find.text('舊作業'), findsOneWidget);
    expect(_key('home-refresh-failed'), findsNothing);

    await _pull(tester);
    expect(a.calls('GET', '/me/home'), hasLength(2));
    expect(find.text('上次更新：10:30'), findsOneWidget);

    online = true;
    await _pull(tester);
    expect(a.calls('GET', '/me/home'), hasLength(3));
    expect(_key('saved-copy-note'), findsNothing);
    expect(find.text('新作業'), findsOneWidget);

    // Over the server's own data it is the failed refresh that is told.
    online = false;
    await _pull(tester);
    expect(_key('saved-copy-note'), findsNothing);
    expect(_key('home-refresh-failed'), findsOneWidget);
  });

  testWidgets('the scroll position stays when the answer replaces the copy', (tester) async {
    List<Object> many(String title) => [for (var i = 0; i < 20; i++) todo('h$i', title: '$title $i')];
    await savePages(
      mondayMorning,
      home: _saved(todos: many('舊')),
      courses: _courses,
      classes: const [],
    );
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), clock: () => mondayMorning);
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pumpAndSettle();
    ScrollableState scrollable() => tester.state<ScrollableState>(find.byType(Scrollable).first);
    final before = scrollable();
    final offset = before.position.pixels;
    expect(offset, greaterThan(300));
    answer.complete(json(_saved(todos: many('新'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('新 '), findsWidgets);
    expect(scrollable(), same(before));
    expect(scrollable().position.pixels, offset);
  });

  group('a copy with nothing in it', () {
    // A Sunday: no class.
    final sunday = mondayMorning.add(const Duration(days: 6));
    const claim = '目前沒有待處理事項';
    const buttons = ['建立課程', '加入課程', '查看課表'];
    Map<String, dynamic> nothing(DateTime at) => homeJson(serverNow: at.millisecondsSinceEpoch);
    List<Offset> places(WidgetTester tester) => [for (final b in buttons) tester.getTopLeft(find.text(b))];

    for (final (name, size, scale) in [
      ('a phone', const Size(390, 844), 1.0),
      ('a phone with large text', const Size(320, 1400), 2.0),
      ('a wide window', const Size(1280, 900), 1.0),
    ]) {
      testWidgets('$name: header and buttons at once, the claim only from the server, and nothing moves', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await savePages(mondayMorning, home: nothing(mondayMorning), courses: _courses, classes: const []);
        final answer = Completer<FakeResponse>();
        await startOnCopy(
          tester,
          await api((o) => answer.future),
          clock: () => sunday,
          size: size,
          eachFrame: () {
            expect(find.text(claim), findsNothing);
            expect(find.byType(HomeSkeletonSections), findsNothing);
          },
        );
        expect(_key('home-header'), findsOneWidget);
        expect(_key('home-all-clear-unknown'), findsOneWidget);
        expect(_key('home-today-empty'), findsNothing);
        final before = places(tester);
        answer.complete(json(nothing(sunday)));
        await tester.pumpAndSettle();
        expect(find.text(claim), findsOneWidget);
        expect(_key('home-all-clear-unknown'), findsNothing);
        expect(places(tester), before);
      });
    }

    testWidgets('the buttons lead somewhere before the answer', (tester) async {
      await savePages(mondayMorning, home: nothing(mondayMorning), courses: _courses, classes: const []);
      final answer = Completer<FakeResponse>();
      final c = await startOnCopy(tester, await api((o) => answer.future), clock: () => sunday);
      await tester.tap(_key('home-join-course'));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/join');
      answer.complete(json(nothing(sunday)));
      await tester.pumpAndSettle();
    });

    for (final whole in [true, false]) {
      testWidgets('without a connection: the note and the buttons, no claim${whole ? '' : ', nor one about classes'}', (tester) async {
        await savePages(mondayMorning, home: nothing(mondayMorning), courses: _courses, classes: whole ? const [] : null);
        await startOnCopy(tester, await api((o) async => offline(o)), clock: () => sunday);
        expect(_key('saved-copy-note'), findsOneWidget);
        expect(_key('home-today-empty'), whole ? findsOneWidget : findsNothing);
        for (final b in buttons) {
          expect(find.text(b), findsOneWidget);
        }
        expect(find.text(claim), findsNothing);
        expect(_key('home-all-clear'), findsNothing);
        expect(_key('home-all-clear-unknown'), findsNothing);
        expect(_key('home-skeleton-sections'), findsNothing);
      });
    }
  });

  testWidgets('"no classes today" is not said without the whole timetable', (tester) async {
    await savePages(mondayMorning, home: _saved(), courses: _courses);
    final answer = Completer<FakeResponse>();
    final sunday = mondayMorning.add(const Duration(days: 6));
    await startOnCopy(tester, await api((o) => answer.future), clock: () => sunday, size: const Size(1280, 900));
    expect(find.text('舊作業'), findsOneWidget);
    expect(_key('home-today-empty'), findsNothing);
    expect(_key('home-today-unknown'), findsOneWidget);
    answer.complete(json(homeJson(serverNow: sunday.millisecondsSinceEpoch, todo: [todo('h1')])));
    await tester.pumpAndSettle();
    expect(_key('home-today-unknown'), findsNothing);
    expect(_key('home-today-empty'), findsOneWidget);
  });

  testWidgets('"mark all read" waits for the answer', (tester) async {
    await savePages(mondayMorning, home: _saved(), courses: _courses, classes: const []);
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), clock: () => mondayMorning, size: const Size(390, 3000));
    bool offered() => tester.widget<UIconButton>(_key('home-mark-all-read')).onPressed != null;
    expect(offered(), isFalse);
    answer.complete(json(_saved()));
    await tester.pumpAndSettle();
    expect(offered(), isTrue);
  });

  testWidgets('no connection: a hand-added class still shows its details, which cannot be edited', (tester) async {
    await savePages(
      mondayMorning,
      home: _saved(),
      courses: _courses,
      classes: [
        {...meetingJson('p1', 1, 7, 7), 'title': '社團'},
      ],
    );
    final a = await api((o) async => offline(o));
    a.routes['GET /me/timetable'] = (o) async => offline(o);
    await startOnCopy(tester, a, clock: () => mondayMorning, size: const Size(390, 3000));
    await tester.tap(_key('home-today-p1'));
    await tester.pumpAndSettle();
    expect(_key('timetable-details-personal:p1-p1'), findsOneWidget);
    expect(_key('timetable-edit-entry'), findsNothing);
  });

  testWidgets('a timetable copy that cannot be read costs its classes, not the page', (tester) async {
    await savePages(
      mondayMorning,
      home: _saved(),
      courses: _courses,
      classes: [
        {'title': '沒有時間的課'},
      ],
    );
    await startOnCopy(tester, await api((o) async => offline(o)), clock: () => mondayMorning);
    expect(find.text('舊作業'), findsOneWidget);
    expect(_key('home-today-m1'), findsOneWidget);
  });

  testWidgets('the classes are not counted without the whole timetable', (tester) async {
    await savePages(mondayMorning, home: _saved(), courses: _courses);
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), clock: () => mondayMorning);
    Finder count() => find.descendant(of: _key('home-today'), matching: find.text('1'));
    expect(_key('home-today-m1'), findsOneWidget);
    expect(tester.widget<Text>(_key('home-summary')).data, '1 項待辦 · 1 則未讀公告');
    expect(count(), findsNothing);
    answer.complete(json(_saved()));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(_key('home-summary')).data, contains('1 堂課'));
    expect(count(), findsOneWidget);
  });

  for (final (what, courses, classes, time) in [
    ('the course list today comes from', 0, 1, '10:30'),
    ('the hand-added classes when none is today', 1, 0, '11:30'),
  ]) {
    testWidgets('the note and the age of $what', (tester) async {
      DateTime at(int hours) => mondayMorning.add(Duration(hours: hours));
      // The older copy first: written later, a copy is not older.
      if (courses == 0) await savePages(at(0), courses: _courses);
      if (classes == 0) await savePages(at(0), classes: const []);
      await savePages(at(1), home: _saved(), courses: courses == 1 ? _courses : null, classes: classes == 1 ? const [] : null);
      await startOnCopy(tester, await api((o) async => offline(o)), clock: () => at(2));
      expect(_key('home-today-m1'), findsOneWidget);
      expect(find.text('上次更新：$time'), findsOneWidget);
    });
  }

  testWidgets('a copy still open after midnight turns to the new day with the page', (tester) async {
    await savePages(mondayMorning, home: _saved(), courses: _courses, classes: const []);
    var now = mondayMorning;
    await startOnCopy(tester, await api((o) async => offline(o)), clock: () => now);
    expect(_key('home-today-m1'), findsOneWidget);
    now = now.add(const Duration(days: 1));
    // Any rebuild of the page will do, as with the server's data.
    tester.element(find.byType(HomePage)).markNeedsBuild();
    await tester.pumpAndSettle();
    expect(_key('home-today-m2'), findsOneWidget);
    expect(_key('home-today-m1'), findsNothing);
  });

  testWidgets('a refusal shows, not the copy', (tester) async {
    await savePages(mondayMorning, home: _saved(), courses: _courses);
    await startOnCopy(tester, await api((o) async => FakeResponse.error(403, 'common.errForbidden')), clock: () => mondayMorning);
    expect(find.text('舊作業'), findsNothing);
    expect(_key('saved-copy-note'), findsNothing);
  });

  group('kept for the next start', () {
    testWidgets('Home and the course list that came with it, without what is open now', (tester) async {
      final a = await signedInApi({
        ...courseRoutes(),
        'GET /me/home': (o) async => json({
          ..._saved(),
          'courses': {'results': _courses},
        }),
      }, me: savedMe());
      await bootApp(tester, a, extra: [clockProvider.overrideWithValue(() => mondayMorning)]);
      final kept = await keptPages(mondayMorning);
      final home = kept.read('u1', CacheEntry.home)!;
      expect(home.savedAt.isAtSameMomentAs(mondayMorning), isTrue);
      expect(home.data.keys, containsAll(<String>['todo', 'announcements']));
      expect(home.data.keys, isNot(anyOf(contains('live'), contains('today'), contains('study'))));
      expect(coursesFromJson(kept.read('u1', CacheEntry.courses)!.data).map((c) => c.id), ['c1', 'c2']);
    });

    testWidgets('a course list read after Home was asked is not replaced by the older one', (tester) async {
      var now = mondayMorning;
      final answer = Completer<FakeResponse>();
      final a = await signedInApi({
        ...courseRoutes(list: [courseSummary('c3', '剛加入的課')]),
        'GET /me/home': (o) => answer.future,
      }, me: savedMe());
      final c = await bootApp(tester, a, settle: false, extra: [clockProvider.overrideWithValue(() => now)]);
      now = now.add(const Duration(seconds: 1));
      c.invalidate(coursesProvider);
      final read = c.read(coursesProvider.future);
      await pumpFrames(tester);
      await read;
      now = now.add(const Duration(seconds: 1));
      answer.complete(
        json({
          ..._saved(),
          'courses': {'results': _courses},
        }),
      );
      await tester.pumpAndSettle();
      final kept = await keptPages(now);
      expect(coursesFromJson(kept.read('u1', CacheEntry.courses)!.data).map((c) => c.id), ['c3']);
    });

    testWidgets('an answer landing after sign-out is not written', (tester) async {
      await savePages(mondayMorning, home: _saved(), courses: _courses);
      final answer = Completer<FakeResponse>();
      final a = await signedInApi({
        ...courseRoutes(),
        'GET /me/home': (o) => answer.future,
        'POST /auth/logout': (o) async => json({'ok': true}),
      }, me: savedMe());
      final c = await startOnCopy(tester, a, clock: () => mondayMorning);
      final out = c.read(sessionProvider).logout();
      await tester.pumpAndSettle();
      await out;
      answer.complete(
        json({
          ..._saved(),
          'courses': {'results': _courses},
        }),
      );
      await tester.pumpAndSettle();
      final kept = await keptPages(mondayMorning);
      for (final entry in [CacheEntry.account, CacheEntry.home, CacheEntry.courses]) {
        expect(kept.read('u1', entry), isNull, reason: entry);
      }
    });
  });
}
