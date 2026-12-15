import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/features/seb/exam_session_page.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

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

  test('the notice that leads there', () {
    expect(SessionNotice.values, contains(SessionNotice.examEnded));
  });
}
