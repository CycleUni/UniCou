import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/config/app_version.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/storage/local_store.dart';
import 'package:unicou_app/core/update/last_route.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final now = DateTime(2026, 12, 23, 9);

  test('pages that are never opened again', () {
    for (final p in [
      '/',
      '/login',
      '/consent',
      '/update',
      '/exam-session',
      '/exam-code?cid=1&aid=2',
      '/seb/quit',
      '/@ming?pass=secret',
      '/courses/join?code=ABC123',
      '/shared-questions?key=secret',
      '/courses/c1/exam/a1',
      '/courses/c1/live',
      '/courses/c1/live/a1/projector',
      '/courses/c1/attendance/check-in?sheet=s1&code=123456',
      '/courses/c1/attendance/s1/code',
    ]) {
      expect(restorablePath(Uri.parse(p)), isNull, reason: p);
    }
  });

  test('only the path, the tab and the view are kept', () {
    expect(restorablePath(Uri.parse('/courses/c1/assignments/h1')), '/courses/c1/assignments/h1');
    expect(restorablePath(Uri.parse('/questions?tab=sets&x=1')), '/questions?tab=sets');
    expect(restorablePath(Uri.parse('/courses/c1/stats?view=grades&x=1')), '/courses/c1/stats?view=grades');
    expect(restorablePath(Uri.parse('/courses/c1/activities/a1/grading?user=u2')), '/courses/c1/activities/a1/grading');
  });

  group('takeAfterUpdate', () {
    const store = LastRouteStore();
    Future<void> save() => store.save(user: 'u1', path: '/me', version: 'android/0.1.0+1', now: now);

    test('another version within half an hour gets the page, once', () async {
      await save();
      final later = now.add(const Duration(minutes: 29));
      expect(await store.takeAfterUpdate(version: 'android/0.1.0+2', now: later), (user: 'u1', path: '/me'));
      expect(await store.takeAfterUpdate(version: 'android/0.1.0+2', now: later), isNull);
    });

    test('an ordinary start of the same version, or one too late, does not', () async {
      await save();
      expect(await store.takeAfterUpdate(version: 'android/0.1.0+1', now: now), isNull);
      await save();
      expect(await store.takeAfterUpdate(version: 'android/0.1.0+2', now: now.add(const Duration(minutes: 31))), isNull);
    });

    test('signing out removes it', () async {
      await save();
      await const LocalStore().clearSession();
      expect(await store.takeAfterUpdate(version: 'android/0.1.0+2', now: now), isNull);
    });
  });

  group('in the app', () {
    testWidgets('the first landing after an update is the page it was on', (tester) async {
      final api = await signedInApi(courseRoutes());
      final c = await bootApp(tester, api, extra: [savedRouteProvider.overrideWithValue((user: 'u1', path: '/timetable'))]);
      expect(currentPath(c), '/timetable');
      c.read(routerProvider).go('/home');
      await tester.pumpAndSettle();
      expect(currentPath(c), '/home', reason: 'only once');
    });

    testWidgets('a link wins, and so does another account', (tester) async {
      final api = await signedInApi(courseRoutes());
      final extra = [savedRouteProvider.overrideWithValue((user: 'u1', path: '/timetable'))];
      expect(currentPath(await bootApp(tester, api, location: '/notifications', extra: extra)), '/notifications');
    });

    testWidgets("another account's page is not opened", (tester) async {
      final api = await signedInApi(courseRoutes());
      final c = await bootApp(tester, api, extra: [savedRouteProvider.overrideWithValue((user: 'other', path: '/timetable'))]);
      expect(currentPath(c), '/home');
    });

    testWidgets('the page in front is remembered, pushed ones too', (tester) async {
      final api = await signedInApi(courseRoutes());
      final c = await bootApp(tester, api, extra: [appHeaderProvider.overrideWithValue('android/0.1.0+1')]);
      final store = c.read(lastRouteStoreProvider);
      Future<SavedRoute?> saved() => store.takeAfterUpdate(version: 'android/0.2.0+2', now: DateTime.now());

      c.read(routerProvider).go('/timetable');
      await tester.pumpAndSettle();
      unawaited(c.read(routerProvider).push('/me'));
      await tester.pumpAndSettle();
      expect((await saved())?.path, '/me');

      c.read(routerProvider).go('/courses/join');
      await tester.pumpAndSettle();
      expect(await saved(), isNull, reason: 'a page that is not opened again leaves nothing behind');
    });
  });
}
