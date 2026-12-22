import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/storage/local_store.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/courses/course_copy.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../a11y/accessibility_test.dart' show expectAccessible;
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> doneJson({int seb = 0, int missing = 0}) => {
  'status': 'done',
  'course': courseDetail(id: 'c2', title: '微積分（二）'),
  'copied': {'folders': 2, 'activities': 5, 'assignments': 1, 'files': 3, 'files_missing': missing},
  'seb_not_copied': seb,
};

const copying = {'status': 'copying', 'files_done': 100, 'files_total': 250};

Future<FakeApi> teacher(Future<FakeResponse> Function(RequestOptions o) copy, {Map<String, dynamic>? detail}) => signedInApi({
  ...courseRoutes(detail: detail),
  'GET /courses/c2': (o) async => json(courseDetail(id: 'c2', title: '微積分（二）')),
  'GET /courses/c2/folders': (o) async => json({'results': <Object>[]}),
  'POST /courses/c1/copy': copy,
});

Future<void> tapKey(WidgetTester tester, String key, {bool settle = true}) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.pump();
  await tester.tap(find.byKey(ValueKey(key)));
  settle ? await tester.pumpAndSettle() : await pumpFrames(tester);
}

Future<void> openDialog(WidgetTester tester, FakeApi api) async {
  // 2026-12-15 in Taipei: the terms on offer are 115-1 (this term) and 115-2.
  await bootApp(
    tester,
    api,
    location: '/courses/c1/settings',
    size: const Size(390, 2400),
    extra: [clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 15, 4))],
  );
  await tapKey(tester, 'copy-course');
}

Future<void> fill(WidgetTester tester) async {
  await tester.enterText(find.descendant(of: find.byKey(const ValueKey('copy-title')), matching: find.byType(TextField)), '微積分（二）');
  await tester.tap(find.byKey(const ValueKey('course-semester')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('115-2（下學期）').last);
  await tester.pumpAndSettle();
}

List<Object?> keysOf(FakeApi api) => [for (final r in api.calls('POST', '/courses/c1/copy')) r.headers['Idempotency-Key']];

void main() {
  testWidgets('copy: 202 is resent with the same key and body until done, then opens the new course', (tester) async {
    var calls = 0;
    final api = await teacher((o) async => ++calls < 3 ? json({...copying, 'files_done': calls * 100}, 202) : json(doneJson(), 201));
    await openDialog(tester, api);
    expect(find.text('將複製至新課程'), findsOneWidget);
    expect(find.text('不會複製'), findsOneWidget);
    await fill(tester);
    await tapKey(tester, 'copy-start');

    final sent = api.calls('POST', '/courses/c1/copy');
    expect(sent, hasLength(3));
    expect(keysOf(api).toSet(), hasLength(1));
    expect(keysOf(api).first, matches(RegExp(r'^[0-9a-f-]{36}$')));
    for (final r in sent) {
      expect(bodyOf(r), {'title': '微積分（二）', 'semester': '115-2'});
    }
    expect(find.byKey(const ValueKey('copy-done')), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-warn-seb')), findsNothing);
    expect(find.byKey(const ValueKey('copy-warn-files')), findsNothing);

    await tapKey(tester, 'copy-go', settle: false);
    expect(api.calls('GET', '/courses/c2'), isNotEmpty);
  });

  testWidgets('copy dialog meets the accessibility guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    final api = await teacher((o) async => json(doneJson(seb: 2, missing: 1), 201));
    await openDialog(tester, api);
    await expectAccessible(tester);
    await tapKey(tester, 'copy-start');
    await expectAccessible(tester);
    handle.dispose();
  });

  testWidgets('copy: warns about exam security settings and missing files', (tester) async {
    final api = await teacher((o) async => json(doneJson(seb: 2, missing: 1), 201));
    await openDialog(tester, api);
    await tapKey(tester, 'copy-start');
    // Untouched, the server puts the copy in the current term of the course's calendar (SDD §22.62).
    expect(bodyOf(api.calls('POST', '/courses/c1/copy').single), {'title': '微積分'});
    expect(find.textContaining('有 2 份考卷原本設有考試安全設定'), findsOneWidget);
    expect(find.textContaining('1 個檔案'), findsOneWidget);
  });

  testWidgets('copy: progress shows; server errors are retried, then "continue" resends the same key', (tester) async {
    var healthy = false;
    var calls = 0;
    final api = await teacher((o) async {
      if (healthy) return json(doneJson(), 200);
      return ++calls == 1 ? json(copying, 202) : FakeResponse.error(503, 'common.errUnavailable');
    });
    await openDialog(tester, api);
    await fill(tester);
    await tapKey(tester, 'copy-start', settle: false);
    expect(find.text('正在複製檔案：100 / 250'), findsOneWidget);

    // Closing the dialog neither stops the copy nor forgets it.
    await tapKey(tester, 'copy-close', settle: false);
    for (final s in [2, 5, 10]) {
      await tester.pump(Duration(seconds: s));
      await pumpFrames(tester);
    }
    expect(api.calls('POST', '/courses/c1/copy'), hasLength(5));
    await tapKey(tester, 'copy-course');
    expect(find.byKey(const ValueKey('copy-interrupted')), findsOneWidget);

    healthy = true;
    await tapKey(tester, 'copy-resume');
    expect(find.byKey(const ValueKey('copy-done')), findsOneWidget);
    expect(keysOf(api).toSet(), hasLength(1));
    expect(api.calls('POST', '/courses/c1/copy').map(bodyOf).map((b) => '$b').toSet(), hasLength(1));
  });

  testWidgets('copy: a refusal returns to the form and the next try uses a new key', (tester) async {
    var calls = 0;
    final api = await teacher((o) async => ++calls == 1 ? FakeResponse.error(403, 'courses.errCrossSchool') : json(doneJson(), 201));
    await openDialog(tester, api);
    await tapKey(tester, 'copy-start');
    expect(find.byKey(const ValueKey('copy-cross-school')), findsOneWidget);
    await tapKey(tester, 'copy-start');
    expect(find.byKey(const ValueKey('copy-done')), findsOneWidget);
    expect(keysOf(api).toSet(), hasLength(2));
  });

  /// Leaves a copy interrupted: the first request and its three retries all fail.
  Future<void> interrupt(WidgetTester tester) async {
    await fill(tester);
    await tapKey(tester, 'copy-start', settle: false);
    for (final s in [2, 5, 10]) {
      await tester.pump(Duration(seconds: s));
      await pumpFrames(tester);
    }
    expect(find.byKey(const ValueKey('copy-interrupted')), findsOneWidget);
  }

  /// A page reload: everything in memory goes, storage stays.
  Future<void> reload(WidgetTester tester, FakeApi api) async {
    await tester.pumpWidget(const SizedBox());
    await openDialog(tester, api);
  }

  testWidgets('copy: after a reload the unfinished copy resumes with the same key; once done it is forgotten', (tester) async {
    var healthy = false;
    final api = await teacher((o) async => healthy ? json(doneJson(), 200) : FakeResponse.error(503, 'common.errUnavailable'));
    await openDialog(tester, api);
    await interrupt(tester);

    healthy = true;
    await reload(tester, api);
    expect(find.byKey(const ValueKey('copy-interrupted')), findsOneWidget);
    await tapKey(tester, 'copy-resume');
    expect(find.byKey(const ValueKey('copy-done')), findsOneWidget);
    expect(keysOf(api).toSet(), hasLength(1));
    expect(api.calls('POST', '/courses/c1/copy').map(bodyOf).map((b) => '$b').toSet(), hasLength(1));

    await reload(tester, api);
    expect(find.byKey(const ValueKey('copy-start')), findsOneWidget);
    await tapKey(tester, 'copy-start');
    expect(keysOf(api).toSet(), hasLength(2));
  });

  testWidgets('copy: a copy given up stays given up after a reload', (tester) async {
    var healthy = false;
    final api = await teacher((o) async => healthy ? json(doneJson(), 201) : FakeResponse.error(503, 'common.errUnavailable'));
    await openDialog(tester, api);
    await interrupt(tester);
    await tapKey(tester, 'copy-abandon');

    healthy = true;
    await reload(tester, api);
    await tapKey(tester, 'copy-start');
    expect(keysOf(api).toSet(), hasLength(2));
  });

  test('a stored copy older than the server keeps its key is dropped', () async {
    const store = CourseCopyStore();
    final now = DateTime.now().millisecondsSinceEpoch;
    CourseCopyJob job(Duration age) => CourseCopyJob(key: 'k', title: 't', startedAt: now - age.inMilliseconds);
    await store.save('u1', 'c1', job(const Duration(hours: 23)));
    expect((await store.load('u1', 'c1'))?.key, 'k');
    expect(await store.load('u2', 'c1'), isNull);
    await store.save('u1', 'c1', job(courseCopyKeyLife));
    expect(await store.load('u1', 'c1'), isNull);
  });

  test('the dates are kept with the copy; one stored before they were (SDD §22.75) still has its semester', () async {
    const store = CourseCopyStore();
    final now = DateTime.now().millisecondsSinceEpoch;
    const dates = {'date_mode': 'open', 'start_date': null};
    await store.save('u1', 'c1', CourseCopyJob(key: 'k', title: 't', dates: dates, startedAt: now));
    expect((await store.load('u1', 'c1'))?.dates, dates);
    final old = jsonEncode({'key': 'k', 'title': 't', 'semester': '115-2', 'started_at': now});
    await const LocalStore().setString(CourseCopyStore.keyOf('u1', 'c1'), old);
    expect((await store.load('u1', 'c1'))?.dates, {'semester': '115-2'});
    await store.clear('u1', 'c1');
  });

  testWidgets('copy into custom dates: both are asked for, and every resend carries them', (tester) async {
    var calls = 0;
    final api = await teacher((o) async => ++calls < 2 ? json(copying, 202) : json(doneJson(), 201));
    await openDialog(tester, api);
    await tapKey(tester, 'course-date-mode');
    await tester.tap(find.text('自訂日期').last);
    await tester.pumpAndSettle();
    await tapKey(tester, 'copy-start');
    expect(find.text('請選擇日期'), findsNWidgets(2));
    expect(calls, 0);
    for (final (key, day) in [('course-start-date', '20'), ('course-end-date', '28')]) {
      await tapKey(tester, key);
      await tapKey(tester, 'date-day-$day');
      await tapKey(tester, 'date-ok');
    }
    await tapKey(tester, 'copy-start');
    final sent = api.calls('POST', '/courses/c1/copy');
    expect(sent, hasLength(2));
    for (final r in sent) {
      expect(bodyOf(r), {'title': '微積分', 'date_mode': 'range', 'start_date': '2026-12-20', 'end_date': '2026-12-28'});
    }
  });

  testWidgets('copy: offered on an archived course', (tester) async {
    final api = await teacher((o) async => json(doneJson(), 201), detail: {...courseDetail(), 'archived_at': 5});
    await bootApp(tester, api, location: '/courses/c1/settings', size: const Size(390, 2400));
    expect(find.byKey(const ValueKey('copy-course')), findsOneWidget);
  });

  testWidgets('copy: hidden from a co-teacher, a TA and a non-teacher account', (tester) async {
    for (final (detail, role) in [
      ({...courseDetail(), 'is_primary': false}, 'teacher'),
      (courseDetail(role: 'ta'), 'teacher'),
      (courseDetail(), 'ta'),
    ]) {
      final api = await signedInApi(
        courseRoutes(detail: detail),
        me: meJson(role: role),
      );
      await bootApp(tester, api, location: '/courses/c1/settings', size: const Size(390, 2400));
      expect(find.byKey(const ValueKey('archive-course-card')), findsOneWidget);
      expect(find.byKey(const ValueKey('copy-course-card')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('copy dialog fits a narrow phone at 200% text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = await teacher((o) async => json(doneJson(seb: 2, missing: 1), 201));
    await bootApp(tester, api, location: '/courses/c1/settings', size: const Size(320, 640));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('copy-course')), 300, scrollable: find.byType(Scrollable).last);
    await tapKey(tester, 'copy-course');
    expect(find.byType(UDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tapKey(tester, 'copy-start');
    expect(find.byKey(const ValueKey('copy-done')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
