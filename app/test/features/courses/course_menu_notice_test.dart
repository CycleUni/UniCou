import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

final _notice = find.byKey(const ValueKey('course-menu-notice'));

Map<String, dynamic> _me({String role = 'teacher', List<String> hints = const ['onboarding']}) => {
  ...meJson(id: role == 'student' ? 's1' : 'u1', role: role),
  'dismissed_hints': hints,
};

void main() {
  testWidgets('a teacher who knew the old menu is told once, on the class page', (tester) async {
    final patches = <Object?>[];
    final api = await signedInApi({
      ...courseRoutes(),
      'PATCH /me': (o) async {
        patches.add(o.data);
        return json(_me(hints: ['onboarding', 'course_menu_groups']));
      },
    }, me: _me());
    final c = await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, settle: false);
    expect(find.text('課程選單重新整理了：點名在「上課」，名單與統計在「學生與成績」。'), findsOneWidget);
    Future<void> go(String tab) async {
      c.read(routerProvider).go('/courses/c1/$tab');
      await pumpFrames(tester);
    }

    // It scrolls with the page instead of taking room from it.
    expect(find.ancestor(of: _notice, matching: find.byKey(const ValueKey('class-page'))), findsOneWidget);
    await go('assignments');
    expect(_notice, findsNothing);
    await go('live');
    await tester.tap(find.byKey(const ValueKey('course-menu-notice-close')));
    await pumpFrames(tester);
    expect(_notice, findsNothing);
    expect(patches, [
      {'dismiss_hint': 'course_menu_groups'},
    ]);
    await go('assignments');
    await go('live');
    expect(_notice, findsNothing);
  });

  testWidgets('closed while offline: it stays away for this run', (tester) async {
    final api = await signedInApi({...courseRoutes(), 'PATCH /me': (o) async => FakeResponse.error(500, 'common.errInternal')}, me: _me());
    final c = await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, settle: false);
    await tester.tap(find.byKey(const ValueKey('course-menu-notice-close')));
    await pumpFrames(tester);
    c.read(routerProvider).go('/courses/c1/attendance');
    await pumpFrames(tester);
    c.read(routerProvider).go('/courses/c1/live');
    await pumpFrames(tester);
    expect(_notice, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second course of their own is as good a sign as a closed guide', (tester) async {
    final api = await signedInApi(
      courseRoutes(list: [courseSummary('c1', '微積分'), courseSummary('c2', '線性代數')]),
      me: _me(hints: const []),
    );
    final c = await bootApp(tester, api, location: '/courses', settle: false);
    await pumpFrames(tester);
    c.read(routerProvider).go('/courses/c1/live');
    await pumpFrames(tester, 20);
    await connectLive(tester, api, settle: false);
    expect(_notice, findsOneWidget);
  });

  testWidgets('not for a new teacher, a student, or an account that closed it', (tester) async {
    for (final (who, role, hints) in [
      ('a new teacher', 'owner', const <String>[]),
      ('a student', 'student', const ['onboarding']),
      ('closed before', 'owner', const ['onboarding', 'course_menu_groups']),
    ]) {
      final api = await signedInApi(
        courseRoutes(detail: courseDetail(role: role)),
        me: _me(role: role == 'student' ? 'student' : 'teacher', hints: hints),
      );
      await bootApp(tester, api, location: '/courses/c1/live', settle: false);
      await connectLive(tester, api, settle: false);
      expect(_notice, findsNothing, reason: who);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('not while a question is open', (tester) async {
    final api = await signedInApi({...courseRoutes(), ...activityRoutes(activity: activityJson(status: 'open'))}, me: _me());
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, activities: [liveActivity()], settle: false);
    expect(_notice, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
