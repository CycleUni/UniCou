import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/courses/courses_repository.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/saved_pages.dart';

final _at = DateTime.utc(2026, 11, 23, 2, 30);
Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  /// Home does not answer: the list has to ask for itself.
  Future<FakeApi> api(Future<FakeResponse> Function(RequestOptions o) courses) =>
      signedInApi({...courseRoutes(), 'GET /me/home': (o) async => offline(o), 'GET /courses': courses}, me: savedMe());

  testWidgets('the course list shows the copy, then the answer in its place', (tester) async {
    List<Map<String, dynamic>> many(String title) => [for (var i = 0; i < 20; i++) courseSummary('c$i', '$title $i')];
    await savePages(_at, courses: many('舊課'));
    final answer = Completer<FakeResponse>();
    final a = await api((o) => answer.future);
    var skeleton = false;
    final c = await startOnCopy(
      tester,
      a,
      location: '/courses',
      clock: () => _at,
      eachFrame: () => skeleton |= _key('skeleton').evaluate().isNotEmpty,
    );
    expect(skeleton, isFalse);
    expect(find.text('舊課 0'), findsOneWidget);
    expect(_key('saved-copy-note'), findsNothing);
    expect(c.read(coursesProvider).hasValue, isFalse);
    expect(c.read(knownCoursesProvider), isNull);

    await tester.drag(_key('course-card-c1'), const Offset(0, -500));
    await tester.pumpAndSettle();
    ScrollableState scrollable() =>
        tester.state<ScrollableState>(find.descendant(of: _key('course-cards'), matching: find.byType(Scrollable)).first);
    final before = scrollable();
    final offset = before.position.pixels;
    expect(offset, greaterThan(300));
    answer.complete(json({'results': many('新課')}));
    await tester.pumpAndSettle();
    expect(find.textContaining('新課'), findsWidgets);
    expect(find.textContaining('舊課'), findsNothing);
    expect(scrollable(), same(before));
    expect(scrollable().position.pixels, offset);
    expect(a.calls('GET', '/courses'), hasLength(1));
    final kept = await keptPages(_at);
    expect(coursesFromJson(kept.read('u1', CacheEntry.courses)!.data).first.title, '新課 0');
  });

  testWidgets('an empty saved course list shows loading, not "no courses yet"', (tester) async {
    await savePages(_at, courses: const []);
    final answer = Completer<FakeResponse>();
    await startOnCopy(tester, await api((o) => answer.future), location: '/courses', clock: () => _at);
    expect(_key('skeleton'), findsOneWidget);
    expect(_key('courses-empty'), findsNothing);
    answer.complete(json({'results': <Object>[]}));
    await tester.pumpAndSettle();
    expect(_key('courses-empty'), findsOneWidget);
  });

  testWidgets('no connection: the copy with its note, until a pull gets through', (tester) async {
    await savePages(_at, courses: [courseSummary('c1', '舊課')]);
    var online = false;
    final a = await api(
      (o) async => online
          ? json({
              'results': [courseSummary('c1', '新課')],
            })
          : offline(o),
    );
    await startOnCopy(tester, a, location: '/courses', clock: () => _at.add(const Duration(hours: 1)));
    expect(find.text('舊課'), findsOneWidget);
    expect(find.text('上次更新：10:30'), findsOneWidget);
    Future<void> pull() async {
      await tester.drag(_key('course-card-c1'), const Offset(0, 300));
      await tester.pumpAndSettle();
    }

    final before = a.calls('GET', '/courses').length;
    await pull();
    expect(a.calls('GET', '/courses'), hasLength(before + 1));
    expect(find.text('上次更新：10:30'), findsOneWidget);
    online = true;
    await pull();
    expect(find.text('新課'), findsOneWidget);
    expect(_key('saved-copy-note'), findsNothing);
  });

  testWidgets('a refusal shows, not the copy', (tester) async {
    await savePages(_at, courses: [courseSummary('c1', '舊課')]);
    await startOnCopy(
      tester,
      await api((o) async => FakeResponse.error(403, 'common.errForbidden')),
      location: '/courses',
      clock: () => _at,
    );
    expect(find.text('舊課'), findsNothing);
    expect(_key('saved-copy-note'), findsNothing);
  });

  testWidgets('without a copy the first start loads as before', (tester) async {
    final answer = Completer<FakeResponse>();
    await bootApp(
      tester,
      await api((o) => answer.future),
      location: '/courses',
      settle: false,
      extra: [clockProvider.overrideWithValue(() => _at)],
    );
    expect(_key('skeleton'), findsOneWidget);
    answer.complete(json({'results': <Object>[]}));
    await tester.pumpAndSettle();
  });
}
