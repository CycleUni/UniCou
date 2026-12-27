import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/network/providers.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/seb/exam_session_page.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';
import '../exam/exam_answer_test.dart' show liveExam, mine, receipt, studentApi, tapKey;
import '../exam/exam_entry_test.dart' show entryJson;
import '../exam/exam_fixtures.dart';

void main() {
  group('the short code screen in the exam browser (docs/05-seb-api.md §4.3)', () {
    testWidgets('signs in with the typed code', (tester) async {
      final api = FakeApi({
        'POST /seb/short-login': (o) async {
          expect(bodyOf(o), containsPair('activity_id', 'a1'));
          expect(bodyOf(o), containsPair('code', 'abcd-efgh'));
          return json({
            'access_token': 'at',
            'refresh_token': 'rt',
            'access_expires_at': 1,
            'user': {
              ...meJson(role: 'student'),
              'exam_session': {'activity_id': 'a1', 'course_id': 'c1', 'ends_at': 1000},
            },
          });
        },
      });
      await pumpApp(
        tester,
        const ExamCodePage(courseId: 'c1', activityId: 'a1'),
        overrides: api.overrides(),
      );
      expect(find.text('輸入考試登入碼'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('exam-code-field')), 'abcd-efgh');
      await tester.tap(find.byKey(const ValueKey('exam-code-submit')));
      await tester.pumpAndSettle();
      final scope = ProviderScope.containerOf(tester.element(find.byType(ExamCodePage)));
      expect((scope.read(authStateProvider) as SignedIn).examSession?.activityId, 'a1');
    });

    testWidgets('a wrong or old code says so under the field', (tester) async {
      final api = FakeApi({'POST /seb/short-login': (o) async => FakeResponse.error(401, 'common.errUnauthorized')});
      await pumpApp(
        tester,
        const ExamCodePage(courseId: 'c1', activityId: 'a1'),
        overrides: api.overrides(),
      );
      await tester.enterText(find.byKey(const ValueKey('exam-code-field')), 'ABCD-EFGH');
      await tester.tap(find.byKey(const ValueKey('exam-code-submit')));
      await tester.pumpAndSettle();
      expect(find.text('登入碼不對或已過期，請重新取得'), findsOneWidget);
    });
  });

  testWidgets('once the exam-only session is over: a plain page to leave SEB', (tester) async {
    await pumpApp(tester, const ExamEndedPage());
    expect(find.text('考試已結束'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-ended-quit')), findsOneWidget);
  });

  group('an exam-only session (docs/05-seb-api.md §4.2)', () {
    Future<ProviderContainer> boot(WidgetTester tester, {required bool openBook}) async {
      final endsAt = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch;
      final api = await studentApi({
        'GET /me': (o) async => json({
          ...meJson(id: 's1', role: 'student'),
          'exam_session': {'activity_id': 'q1', 'course_id': 'c1', 'ends_at': endsAt},
        }),
        'GET /activities/q1/seb/status': (o) async => json({
          'mode': 'required',
          'required': true,
          'exempt': false,
          'satisfied': true,
          'methods': {'seb': true, 'take_a_test': false},
          'open_book': openBook,
        }),
      });
      final c = await bootApp(tester, api, location: '/exam-session', settle: false, size: const Size(600, 1600));
      await connectLive(tester, api, activities: [liveExam()]);
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets('closed book: no materials button, and nothing else to go to', (tester) async {
      final c = await boot(tester, openBook: false);
      expect(find.byKey(const ValueKey('exam-session-page')), findsOneWidget);
      expect(find.byKey(const ValueKey('seb-materials')), findsNothing);
      c.read(routerProvider).go('/courses/c1/announcements');
      await pumpFrames(tester);
      expect(currentPath(c), '/exam-session');
    });

    testWidgets('open book: the materials button opens the course announcements, and nothing past them', (tester) async {
      final c = await boot(tester, openBook: true);
      await tester.tap(find.byKey(const ValueKey('seb-materials')));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c1/announcements');
      c.read(routerProvider).go('/courses/c1/live');
      await pumpFrames(tester);
      expect(currentPath(c), '/exam-session');
    });
  });

  testWidgets('a hand-in still waiting when the exam-only session ends is said there, and nobody else\'s', (tester) async {
    Map<String, Object> left(String user, String target) => {
      'uc.v1.u.$user.outbox.$target': jsonEncode({
        'send': {'kind': 'exam', 'target': target, 'course': 'c1', 'user': user, 'key': 'k-$user'},
        'state': 'waiting',
      }),
    };
    SharedPreferences.setMockInitialValues({...left('s1', 'q1'), ...left('s2', 'q2')});
    final endsAt = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch;
    // No answer before the session is over, so no receipt is kept: only the device's storage knows of the hand-in.
    final never = Completer<void>();
    final api = await studentApi({
      'GET /me': (o) async => json({
        ...meJson(id: 's1', role: 'student'),
        'exam_session': {'activity_id': 'q1', 'course_id': 'c1', 'ends_at': endsAt},
      }),
      'GET /activities/q1/my-response': (o) async {
        await never.future;
        return json(mine(const []));
      },
    });
    final c = await bootApp(tester, api, location: '/exam-session', settle: false, size: const Size(600, 1600));
    await pumpFrames(tester);
    c.read(sessionEndedProvider.notifier).signal();
    await pumpFrames(tester);
    expect(currentPath(c), '/exam-ended');
    expect(find.byKey(const ValueKey('exam-ended-outbox-q1')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-ended-outbox-q2')), findsNothing);
    expect(find.byKey(const ValueKey('exam-ended-no-pending')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with nobody known to have sat the exam here, it does not claim that nothing is waiting', (tester) async {
    await pumpApp(tester, const ExamEndedPage());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-ended-no-pending')), findsNothing);
  });

  testWidgets('an exam-only session follows the exam\'s rules: its own length before the start, no question after the hand-in', (
    tester,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    var started = false, handedIn = false;
    final api = await studentApi({
      'GET /me': (o) async => json({
        ...meJson(id: 's1', role: 'student'),
        'exam_session': {'activity_id': 'q1', 'course_id': 'c1', 'ends_at': now + 3600000},
      }),
      'GET /activities/q1/exam-entry': (o) async =>
          json({...entryJson(state: started ? 'started' : 'ready', endsAt: null), 'timing': 'personal', 'duration_sec': 1800}),
      'GET /activities/q1': (o) async {
        started = true;
        return json({
          ...examJson(
            student: true,
            items: handedIn ? const [] : [examItem('i2', type: 'text', prompt: '說明理由', withKey: false)],
            mySubmission: submissionJson(status: handedIn ? 'submitted' : 'in_progress', submittedAt: handedIn ? now : null),
            exam: const {'multi_scoring': 'all_or_nothing', 'timing': 'personal', 'review': 'score'},
          ),
          'my_window': {'state': 'class', 'ends_at': now + 1800000},
          'my_ends_at': now + 1800000,
        });
      },
      'GET /activities/q1/my-response': (o) async => json({
        ...mine(
          const [],
          submission: submissionJson(status: handedIn ? 'submitted' : 'in_progress', submittedAt: handedIn ? now : null),
        ),
        'review': 'score',
      }),
      'POST /activities/q1/submission': (o) async {
        handedIn = true;
        return json(receipt());
      },
    });
    await bootApp(tester, api, location: '/exam-session', settle: false, size: const Size(600, 1600));
    await connectLive(
      tester,
      api,
      activities: [
        {
          ...liveExam(),
          'ends_at': null,
          'my_window': {'state': 'class', 'ends_at': null},
          'my_ends_at': null,
          'review': 'score',
        },
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('30 分鐘'), findsOneWidget);
    expect(find.byKey(const ValueKey('countdown')), findsNothing);
    await tapKey(tester, 'exam-entry-start');
    expect(find.byKey(const ValueKey('countdown')), findsOneWidget);
    expect(find.text('說明理由'), findsOneWidget);
    await tapKey(tester, 'exam-submit');
    await tapKey(tester, 'exam-hand-in');
    expect(find.byKey(const ValueKey('submitted-receipt')), findsOneWidget);
    expect(find.text('說明理由', skipOffstage: false), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('the notice that leads there', () {
    expect(SessionNotice.values, contains(SessionNotice.examEnded));
  });
}
