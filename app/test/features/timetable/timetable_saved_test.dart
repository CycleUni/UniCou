import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/notifications/local_notifier.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/features/courses/courses_repository.dart';
import 'package:unicou_app/features/timetable/class_reminders.dart';
import 'package:unicou_app/features/timetable/personal_timetable.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../../helpers/app_return.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/fake_local_notifier.dart';
import '../../helpers/saved_pages.dart';
import '../home/home_fixtures.dart';
import 'timetable_test.dart' show algebra, calculus;

Finder _key(String k) => find.byKey(ValueKey(k));

/// Wednesday, periods 8: a hand-added class.
Map<String, dynamic> _club(String title) => {...meetingJson('p1', 3, 7, 7), 'title': title};

void main() {
  Future<FakeApi> api(Future<FakeResponse> Function(RequestOptions o) courses, Future<FakeResponse> Function(RequestOptions o) classes) =>
      signedInApi({
        ...courseRoutes(),
        'GET /me/home': (o) async => offline(o),
        'GET /courses': courses,
        'GET /me/timetable': classes,
      }, me: savedMe());

  testWidgets('the timetable shows the copy, then the answer', (tester) async {
    await savePages(mondayMorning, courses: [calculus], classes: [_club('舊社團')]);
    final courses = Completer<FakeResponse>();
    final classes = Completer<FakeResponse>();
    var skeleton = false;
    final c = await startOnCopy(
      tester,
      await api((o) => courses.future, (o) => classes.future),
      location: '/timetable',
      clock: () => mondayMorning,
      eachFrame: () => skeleton |= _key('skeleton').evaluate().isNotEmpty,
    );
    expect(skeleton, isFalse);
    expect(_key('timetable-block-c1-m1'), findsOneWidget);
    expect(_key('timetable-block-personal:p1-p1'), findsOneWidget);
    expect(_key('saved-copy-note'), findsNothing);
    expect(c.read(personalTimetableProvider).hasValue, isFalse);
    expect(c.read(coursesProvider).hasValue, isFalse);
    final grid = tester.state<ScrollableState>(find.byType(Scrollable).last);

    courses.complete(
      json({
        'results': [algebra],
      }),
    );
    classes.complete(
      json({
        'entries': [_club('新社團')],
        'has_history': false,
      }),
    );
    await tester.pumpAndSettle();
    expect(_key('timetable-block-c1-m1'), findsNothing);
    expect(_key('timetable-block-c2-m3'), findsOneWidget);
    expect(tester.state<ScrollableState>(find.byType(Scrollable).last), same(grid), reason: 'updated in place');
    final kept = await keptPages(mondayMorning);
    expect(ownTimetableFromJson(kept.read('u1', CacheEntry.timetable)!.data).entries.single.title, '新社團');
  });

  testWidgets('a hand-added class out of the copy shows its details, but is not edited', (tester) async {
    await savePages(mondayMorning, courses: [calculus], classes: [_club('舊社團')]);
    final classes = Completer<FakeResponse>();
    await startOnCopy(
      tester,
      await api(
        (o) async => json({
          'results': [calculus],
        }),
        (o) => classes.future,
      ),
      location: '/timetable',
      clock: () => mondayMorning,
    );
    Future<void> open() async {
      await tester.ensureVisible(_key('timetable-block-personal:p1-p1'));
      await tester.tap(_key('timetable-block-personal:p1-p1'));
      await tester.pumpAndSettle();
      expect(_key('timetable-details-personal:p1-p1'), findsOneWidget);
    }

    await open();
    expect(_key('timetable-edit-entry'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    classes.complete(
      json({
        'entries': [_club('新社團')],
        'has_history': false,
      }),
    );
    await tester.pumpAndSettle();
    await open();
    expect(_key('timetable-edit-entry'), findsOneWidget);
  });

  testWidgets('no connection: the note has the older time of the two copies', (tester) async {
    await savePages(mondayMorning, classes: [_club('舊社團')]);
    await savePages(mondayMorning.add(const Duration(hours: 1)), courses: [calculus]);
    await startOnCopy(
      tester,
      await api((o) async => offline(o), (o) async => offline(o)),
      location: '/timetable',
      clock: () => mondayMorning.add(const Duration(hours: 2)),
    );
    expect(find.text('上次更新：10:30'), findsOneWidget);
    expect(_key('timetable-block-c1-m1'), findsOneWidget);
  });

  testWidgets('a copy without any class loads until the server says so', (tester) async {
    await savePages(mondayMorning, courses: [courseSummary('c1', '微積分')], classes: const []);
    final courses = Completer<FakeResponse>();
    await startOnCopy(
      tester,
      await api((o) => courses.future, (o) async => json({'entries': <Object>[]})),
      location: '/timetable',
      clock: () => mondayMorning,
    );
    expect(_key('timetable-empty'), findsNothing);
    expect(_key('skeleton'), findsOneWidget);
    courses.complete(
      json({
        'results': [courseSummary('c1', '微積分')],
      }),
    );
    await tester.pumpAndSettle();
    expect(_key('timetable-empty'), findsOneWidget);
  });

  for (final connected in [true, false]) {
    testWidgets('hand-added classes without any course show from the copy, ${connected ? 'while loading' : 'without a connection'}', (
      tester,
    ) async {
      await savePages(mondayMorning, courses: const [], classes: [_club('舊社團')]);
      final answer = Completer<FakeResponse>();
      Future<FakeResponse> reply(RequestOptions o) => connected ? answer.future : Future.sync(() => offline(o));
      await startOnCopy(tester, await api(reply, reply), location: '/timetable', clock: () => mondayMorning);
      expect(_key('timetable-block-personal:p1-p1'), findsOneWidget);
      expect(_key('skeleton'), findsNothing);
      expect(_key('saved-copy-note'), connected ? findsNothing : findsOneWidget);
      if (connected) answer.complete(json({'results': <Object>[], 'entries': <Object>[]}));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('two empty copies load, and do not say "no class times yet"', (tester) async {
    await savePages(mondayMorning, courses: const [], classes: const []);
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future, (o) => answer.future), location: '/timetable', clock: () => mondayMorning);
    expect(_key('skeleton'), findsOneWidget);
    expect(_key('timetable-empty'), findsNothing);
    answer.complete(json({'results': <Object>[], 'entries': <Object>[]}));
    await tester.pumpAndSettle();
    expect(_key('timetable-empty'), findsOneWidget);
  });

  for (final coursesFromServer in [false, true]) {
    testWidgets('unknown hand-added classes are not "no class times yet", with ${coursesFromServer ? 'an answered' : 'a saved'} empty '
        'course list', (tester) async {
      await savePages(mondayMorning, courses: const []);
      var online = false;
      await startOnCopy(
        tester,
        await api(
          (o) async => online || coursesFromServer ? json({'results': <Object>[]}) : offline(o),
          (o) async => online
              ? json({
                  'entries': [_club('社團')],
                  'has_history': false,
                })
              : offline(o),
        ),
        location: '/timetable',
        clock: () => mondayMorning,
      );
      // The automatic attempts of the hand-added classes, too.
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 7));
      await pumpFrames(tester);
      expect(_key('timetable-empty'), findsNothing);
      expect(find.byType(ErrorView), findsOneWidget);
      online = true;
      await tester.tap(find.text('重試'));
      await pumpFrames(tester);
      expect(_key('timetable-block-personal:p1-p1'), findsOneWidget);
    });
  }

  testWidgets('a saved empty course list says nothing while the hand-added classes are still loading', (tester) async {
    await savePages(mondayMorning, courses: const []);
    final classes = Completer<FakeResponse>();
    await startOnCopy(
      tester,
      await api((o) async => offline(o), (o) => classes.future),
      location: '/timetable',
      clock: () => mondayMorning,
    );
    expect(_key('timetable-empty'), findsNothing);
    expect(_key('skeleton'), findsOneWidget);
    classes.complete(
      json({
        'entries': [_club('社團')],
        'has_history': false,
      }),
    );
    await pumpFrames(tester);
    expect(_key('timetable-block-personal:p1-p1'), findsOneWidget);
  });

  testWidgets('back after 4 minutes: no request; after 6: one GET /me/timetable, the page staying also when it fails', (tester) async {
    var now = mondayMorning;
    Completer<FakeResponse>? held;
    final a = await api(
      (o) async => json({
        'results': [calculus],
      }),
      (o) async => held == null
          ? json({
              'entries': [_club('社團')],
              'has_history': true,
            })
          : held.future,
    );
    await startOnCopy(tester, a, location: '/timetable', clock: () => now);
    await pumpFrames(tester);
    int asked() => a.calls('GET', '/me/timetable').length;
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
    expect(_key('timetable-block-personal:p1-p1'), findsOneWidget);
    expect(_key('skeleton'), findsNothing);
    // Already under way: not asked for again.
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(asked(), 2);
    held.complete(FakeResponse.error(503, 'common.errInternal'));
    await pumpFrames(tester);
    expect(_key('timetable-block-personal:p1-p1'), findsOneWidget);
    expect(_key('timetable-history-open'), findsOneWidget);
    expect(find.byType(ErrorView), findsNothing);

    held = null;
    leaveAndReturn(tester);
    await pumpFrames(tester);
    expect(asked(), 3, reason: 'a failed read counts as old');
  });

  testWidgets('a timetable behind another tab is read once, when it is opened again', (tester) async {
    var now = mondayMorning;
    final a = await api(
      (o) async => json({
        'results': [calculus],
      }),
      (o) async => json({'entries': <Object>[], 'has_history': false}),
    );
    final c = await startOnCopy(tester, a, location: '/timetable', clock: () => now);
    await pumpFrames(tester);
    c.read(routerProvider).go('/questions');
    await pumpFrames(tester);
    now = now.add(const Duration(minutes: 6));
    leaveAndReturn(tester);
    c.read(routerProvider).go('/timetable');
    await pumpFrames(tester);
    expect(a.calls('GET', '/me/timetable'), hasLength(2));
  });

  testWidgets('class reminders are not planned from a copy', (tester) async {
    await savePages(mondayMorning, courses: [calculus], classes: const []);
    final courses = Completer<FakeResponse>();
    final local = FakeLocalNotifier();
    await startOnCopy(
      tester,
      await api((o) => courses.future, (o) async => json({'entries': <Object>[], 'has_history': false})),
      location: '/timetable',
      clock: () => mondayMorning,
      extra: [
        localNotifierProvider.overrideWithValue(local),
        classReminderStoreProvider.overrideWithValue(MemoryClassReminderStore({'u1': const ClassReminderSettings(enabled: true)})),
      ],
    );
    expect(_key('timetable-block-c1-m1'), findsOneWidget);
    expect(local.scheduled, isEmpty);
    courses.complete(
      json({
        'results': [algebra],
      }),
    );
    await tester.pumpAndSettle();
    expect([for (final n in local.sorted) n.title], ['線性代數']);
  });
}
