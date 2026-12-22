import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/seb/seb_lock.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import '../exam/exam_answer_test.dart' show liveExam, studentApi;

/// Inside Safe Exam Browser the App stays on the exam it was opened for (docs/05-seb-api.md §7): the exam, sign-in
/// and leaving SEB, plus the course announcements for an open-book exam.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('where a locked App may go', () {
    const lock = SebLock(courseId: 'c1', activityId: 'q1');
    String? go(SebLock? l, String to) => sebLockRedirect(l, Uri.parse(to));

    test('outside SEB nothing changes', () {
      expect(go(null, '/home'), isNull);
      expect(go(null, '/courses/c1/live'), isNull);
    });

    test('the exam, sign-in, the start-up page and the leave page stay', () {
      for (final to in [
        '/courses/c1/exam/q1',
        '/courses/c1/exam/q1?from=exams',
        '/',
        '/?from=%2Fcourses',
        '/login?from=x',
        '/consent',
        '/seb/quit',
      ]) {
        expect(go(lock, to), isNull, reason: to);
      }
    });

    test('everything else goes back to the exam: the rest of the course, other exams, other courses, the App', () {
      for (final to in [
        '/home',
        '/courses',
        '/courses/c1/live',
        '/courses/c1/exams',
        '/courses/c1/announcements',
        '/courses/c1/exam/q2',
        '/courses/c2/exam/q1',
        '/courses/c1/activities/q1/review',
        '/me',
        '/study',
        '/questions',
        '/questions/s1/practice',
        '/@amy',
      ]) {
        expect(go(lock, to), '/courses/c1/exam/q1', reason: to);
      }
    });

    test('open book: the course announcements and their pages too, nothing more', () {
      const open = SebLock(courseId: 'c1', activityId: 'q1', openBook: true);
      expect(go(open, '/courses/c1/announcements'), isNull);
      expect(go(open, '/courses/c1/announcements/n1'), isNull);
      expect(go(open, '/courses/c2/announcements'), '/courses/c1/exam/q1');
      expect(go(open, '/courses/c1/discussions'), '/courses/c1/exam/q1');
    });

    test('in SEB without knowing the exam (a start URL that is not an exam page): the pages to pick it, else the course list', () {
      const unknown = SebLock();
      for (final to in ['/courses/c9/exam/q9', '/courses', '/courses/c9', '/courses/c9/live', '/courses/c9/exams', '/login', '/seb/quit']) {
        expect(go(unknown, to), isNull, reason: to);
      }
      for (final to in ['/home', '/me', '/courses/c9/discussions', '/courses/c9/announcements', '/study']) {
        expect(go(unknown, to), '/courses', reason: to);
      }
    });
  });

  group('the lock at start-up', () {
    test('only inside SEB; the exam it was opened at, with its one-time code', () {
      final at = Uri.parse('https://x.edu/courses/c1/exam/q1?exam_login=el1.a.b');
      expect(sebLockAtStart(inSeb: false, opened: at), isNull);
      final l = sebLockAtStart(inSeb: true, opened: at)!;
      expect((l.courseId, l.activityId, l.openBook), ('c1', 'q1', false));
    });

    test('a reload on another page keeps the exam this SEB session was opened for', () {
      final stored = const SebLock(courseId: 'c1', activityId: 'q1', openBook: true).encode();
      final l = sebLockAtStart(inSeb: true, opened: Uri.parse('https://x.edu/courses/c1/announcements'), stored: stored)!;
      expect((l.courseId, l.activityId, l.openBook), ('c1', 'q1', true));
      expect(sebLockAtStart(inSeb: true, opened: Uri.parse('https://x.edu/home'), stored: 'garbage'), isA<SebLock>());
      expect(sebLockAtStart(inSeb: true, opened: Uri.parse('https://x.edu/home'))!.activityId, isNull);
    });
  });

  group('the locked App', () {
    Map<String, Object?> status({bool openBook = false}) => {
      'mode': 'required',
      'required': true,
      'exempt': false,
      'satisfied': true,
      'methods': {'seb': true, 'take_a_test': false},
      'open_book': openBook,
    };

    Future<(ProviderContainer, List<int>)> boot(WidgetTester tester, {bool openBook = false}) async {
      final left = <int>[];
      final api = await studentApi({'GET /activities/q1/seb/status': (o) async => json(status(openBook: openBook))});
      final c = await bootApp(
        tester,
        api,
        location: '/courses/c1/exam/q1',
        settle: false,
        size: const Size(600, 1600),
        extra: [
          sebLockAtStartProvider.overrideWithValue(const SebLock(courseId: 'c1', activityId: 'q1')),
          sebLeaveProvider.overrideWithValue(() => left.add(1)),
        ],
      );
      await connectLive(tester, api, activities: [liveExam()]);
      await tester.pumpAndSettle();
      return (c, left);
    }

    testWidgets('navigating anywhere else lands back on the exam', (tester) async {
      final (c, _) = await boot(tester);
      for (final to in ['/home', '/courses/c1/live', '/courses', '/me']) {
        c.read(routerProvider).go(to);
        await pumpFrames(tester);
        expect(currentPath(c), '/courses/c1/exam/q1', reason: to);
      }
      expect(find.byKey(const ValueKey('exam-page')), findsOneWidget);
    });

    testWidgets('back asks to leave SEB; cancelling stays, confirming goes to SEB’s quit page', (tester) async {
      final (c, left) = await boot(tester);
      Future<void> back() async {
        await tester.tap(find.descendant(of: find.byKey(const ValueKey('exam-page')), matching: find.byType(UBackButton)));
        await tester.pumpAndSettle();
      }

      await back();
      expect(find.text('離開 Safe Exam Browser？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/courses/c1/exam/q1');
      expect(left, isEmpty);

      await back();
      await tester.tap(find.byKey(const ValueKey('seb-leave-confirm')));
      await tester.pumpAndSettle();
      expect(left, [1]);
    });

    testWidgets('no course materials button unless the exam is open book', (tester) async {
      await boot(tester);
      expect(find.byKey(const ValueKey('seb-materials')), findsNothing);
    });

    testWidgets('open book: the materials button opens the course announcements, and nothing past them', (tester) async {
      final (c, _) = await boot(tester, openBook: true);
      await tester.tap(find.byKey(const ValueKey('seb-materials')));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c1/announcements');
      c.read(routerProvider).go('/courses/c1/live');
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c1/exam/q1');
    });

    testWidgets('the leave page tells the student to close SEB and offers the way back', (tester) async {
      final (c, _) = await boot(tester);
      c.read(routerProvider).go(sebQuitPath);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('seb-leave-page')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('seb-leave-back')));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c1/exam/q1');
    });
  });
}
