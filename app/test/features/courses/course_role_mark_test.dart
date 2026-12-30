import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/paper/paper.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

final _badge = find.byKey(const ValueKey('course-role-badge'));

Finder _badgeText(String text) => find.descendant(of: _badge, matching: find.text(text));

Finder _tag(String courseId, String text) =>
    find.descendant(of: find.byKey(ValueKey('course-card-$courseId')), matching: find.widgetWithText(PaperTag, text));

void main() {
  Future<FakeApi> openCourse(WidgetTester tester, {required String account, required String role, List<Map<String, dynamic>>? list}) async {
    final api = await signedInApi(
      courseRoutes(
        list: list ?? [courseSummary('c1', '微積分', role: role)],
        detail: courseDetail(role: role),
      ),
      me: meJson(role: account),
    );
    await bootApp(tester, api, location: '/courses/c1/announcements', size: const Size(1280, 900));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('course-title')), findsOneWidget);
    return api;
  }

  testWidgets('course title: the teacher is marked', (tester) async {
    await openCourse(tester, account: 'teacher', role: 'owner');
    expect(_badgeText('教師'), findsOneWidget);
  });

  testWidgets('course title: a TA is marked', (tester) async {
    await openCourse(tester, account: 'student', role: 'ta');
    expect(_badgeText('助教'), findsOneWidget);
  });

  testWidgets('course title: a student account is not told it is a student, and no list is read for it', (tester) async {
    final api = await openCourse(tester, account: 'student', role: 'student');
    expect(_badge, findsNothing);
    expect(api.calls('GET', '/courses'), isEmpty);
  });

  testWidgets('course title: a teacher account with a course of its own is marked in the one it takes', (tester) async {
    await openCourse(
      tester,
      account: 'teacher',
      role: 'student',
      list: [
        courseSummary('c1', '微積分', role: 'student'),
        courseSummary('c2', '線性代數'),
      ],
    );
    expect(_badgeText('學生'), findsOneWidget);
  });

  testWidgets('course title: a teacher account that has opened no course is not marked; the sample is not one', (tester) async {
    await openCourse(
      tester,
      account: 'teacher',
      role: 'student',
      list: [
        courseSummary('c1', '微積分', role: 'student'),
        {...courseSummary('c2', '範例課程'), 'is_sample': true},
      ],
    );
    expect(_badge, findsNothing);
  });

  testWidgets('course list: a student account sees TA tags only', (tester) async {
    final api = await signedInApi(
      courseRoutes(
        list: [
          courseSummary('c1', '微積分', role: 'student'),
          courseSummary('c2', '線性代數', role: 'ta'),
        ],
      ),
      me: meJson(role: 'student'),
    );
    await bootApp(tester, api, location: '/courses');
    expect(_tag('c1', '學生'), findsNothing);
    expect(_tag('c2', '助教'), findsOneWidget);
  });

  testWidgets('course list: a teacher with a course of its own sees both sides', (tester) async {
    final api = await signedInApi(
      courseRoutes(
        list: [
          courseSummary('c1', '微積分', role: 'student'),
          courseSummary('c2', '線性代數'),
        ],
      ),
    );
    await bootApp(tester, api, location: '/courses');
    expect(_tag('c1', '學生'), findsOneWidget);
    expect(_tag('c2', '教師'), findsOneWidget);
  });
}
