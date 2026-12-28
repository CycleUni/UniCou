import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/courses/course_hub_page.dart';
import 'package:unicou_app/shared/ui/ui.dart' show UBackButton;

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Future<ProviderContainer> boot(
  WidgetTester tester,
  String role,
  String location, {
  Size size = const Size(390, 844),
  bool settle = true,
}) async {
  final api = await signedInApi(
    courseRoutes(detail: courseDetail(role: role)),
    me: meJson(id: role == 'student' ? 's1' : 'u1', role: role == 'student' ? 'student' : 'teacher'),
  );
  final c = await bootApp(tester, api, location: location, size: size, settle: settle);
  if (!settle) await pumpFrames(tester);
  return c;
}

/// The page in front (a pushed page counts: `uri` alone stays on the location underneath).
String path(ProviderContainer c) => c.read(routerProvider).routerDelegate.currentConfiguration.last.matchedLocation;

List<String> barLabels(WidgetTester tester) => [for (final d in tester.widget<UContents>(find.byType(UContents)).destinations) d.label];

String? _courseTitle(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('course-title')).first).data;

void main() {
  testWidgets('student phone: seven slots (exams among them) ending in records, hub lists the four entries', (tester) async {
    await boot(tester, 'student', '/courses/c1/hub');
    expect(barLabels(tester), ['即時', '點名', '作業', '考試', '公告', '討論', '紀錄']);
    expect(tester.widget<UContents>(find.byType(UContents)).selectedIndex, 6);
    expect(find.byType(CourseHubPage), findsOneWidget);
    for (final k in ['hub-grades', 'hub-activities', 'hub-stats', 'hub-attendance-mine', 'hub-settings']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget);
    }
    expect(find.descendant(of: find.byKey(const ValueKey('hub-stats')), matching: find.text('統計')), findsOneWidget);
    expect(find.byKey(const ValueKey('hub-roster')), findsNothing);
    expect(find.byKey(const ValueKey('hub-alerts')), findsNothing); // students never see alerts
  });

  testWidgets('staff phone: six slots ending in manage, hub lists the five entries', (tester) async {
    await boot(tester, 'owner', '/courses/c1/hub');
    expect(barLabels(tester), ['即時', '點名', '作業', '公告', '討論', '管理']);
    for (final k in ['hub-activities', 'hub-roster', 'hub-stats', 'hub-alerts', 'hub-settings']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget);
    }
  });

  for (final p in ['activities', 'stats', 'roster', 'settings']) {
    testWidgets('staff on $p: the hub slot is selected; tapping it returns to the hub', (tester) async {
      final c = await boot(tester, 'owner', '/courses/c1/$p');
      final bar = find.byType(UContents);
      expect(tester.widget<UContents>(bar).selectedIndex, 5);
      await tester.tap(find.descendant(of: bar, matching: find.text('管理')));
      await pumpFrames(tester);
      expect(path(c), '/courses/c1/hub');
      expect(find.byType(CourseHubPage), findsOneWidget);
    });
  }

  for (final (p, title) in [('activities', '題目與考卷'), ('stats', '統計'), ('roster', '名單'), ('settings', '設定')]) {
    testWidgets('staff phone on $p: named after the entry; back returns to manage, then to the courses', (tester) async {
      final c = await boot(tester, 'owner', '/courses/c1/hub');
      await tester.tap(find.byKey(ValueKey('hub-$p')));
      await pumpFrames(tester);
      expect(path(c), '/courses/c1/$p');
      expect(_courseTitle(tester), title);
      await tester.tap(find.byKey(const ValueKey('back-to-courses')));
      await pumpFrames(tester);
      expect(path(c), '/courses/c1/hub');
      expect(find.byType(CourseHubPage), findsOneWidget);
      expect(_courseTitle(tester), '微積分');
      await tester.tap(find.byKey(const ValueKey('back-to-courses')));
      await pumpFrames(tester);
      expect(path(c), '/courses');
    });

    testWidgets('staff phone on $p: the system back returns to manage too', (tester) async {
      final c = await boot(tester, 'owner', '/courses/c1/$p');
      await tester.binding.handlePopRoute();
      await pumpFrames(tester);
      expect(path(c), '/courses/c1/hub');
      expect(find.byType(CourseHubPage), findsOneWidget);
    });
  }

  testWidgets('staff phone: learning alerts open over manage, and back returns there', (tester) async {
    final c = await boot(tester, 'owner', '/courses/c1/hub');
    await tester.tap(find.byKey(const ValueKey('hub-alerts')));
    await pumpFrames(tester);
    expect(path(c), '/courses/c1/stats/alerts');
    await tester.tap(find.byType(UBackButton).last);
    await pumpFrames(tester);
    expect(path(c), '/courses/c1/hub');
    expect(find.byType(CourseHubPage), findsOneWidget);
  });

  testWidgets('student phone: back from the course settings returns to records', (tester) async {
    final c = await boot(tester, 'student', '/courses/c1/hub');
    await tester.tap(find.byKey(const ValueKey('hub-settings')));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('back-to-courses')));
    await pumpFrames(tester);
    expect(path(c), '/courses/c1/hub');
  });

  testWidgets('wide window: every tab is in sight, so back leaves the course as before', (tester) async {
    final c = await boot(tester, 'owner', '/courses/c1/roster', size: const Size(1280, 900));
    expect(_courseTitle(tester), '微積分');
    await tester.tap(find.byKey(const ValueKey('back-to-courses')));
    await pumpFrames(tester);
    expect(path(c), '/courses');
  });

  testWidgets('student on stats: hub slot selected', (tester) async {
    await boot(tester, 'student', '/courses/c1/stats');
    expect(tester.widget<UContents>(find.byType(UContents)).selectedIndex, 6);
  });

  testWidgets('hub entries navigate to the existing paths', (tester) async {
    final expected = {
      'owner': {
        'hub-activities': '/courses/c1/activities',
        'hub-roster': '/courses/c1/roster',
        'hub-stats': '/courses/c1/stats',
        'hub-alerts': '/courses/c1/stats/alerts',
        'hub-settings': '/courses/c1/settings',
      },
      'student': {
        'hub-activities': '/courses/c1/hub/activities',
        'hub-stats': '/courses/c1/hub/stats',
        'hub-attendance-mine': '/courses/c1/attendance/mine',
      },
    };
    for (final MapEntry(key: role, value: entries) in expected.entries) {
      for (final MapEntry(key: k, value: p) in entries.entries) {
        final c = await boot(tester, role, '/courses/c1/hub');
        await tester.tap(find.byKey(ValueKey(k)));
        await pumpFrames(tester);
        expect(path(c), p, reason: '$role $k');
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets("a student's records entries open as their own pages; back returns to records", (tester) async {
    for (final (key, title) in [('hub-activities', '作答結果'), ('hub-stats', '統計'), ('hub-attendance-mine', '我的出缺席')]) {
      final c = await boot(tester, 'student', '/courses/c1/hub');
      await tester.tap(find.byKey(ValueKey(key)));
      await pumpFrames(tester);
      // Its own page above the course frame: no course tab strip, the entry's name as the title.
      expect(find.byType(UContents), findsNothing, reason: key);
      expect(find.byType(CourseHubPage), findsNothing, reason: key);
      expect(find.text(title), findsWidgets, reason: key);
      await tester.tap(find.byType(UBackButton).first);
      await pumpFrames(tester);
      expect(path(c), '/courses/c1/hub', reason: key);
      expect(find.byType(CourseHubPage), findsOneWidget, reason: key);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('wide screens keep every tab and no hub', (tester) async {
    await boot(tester, 'owner', '/courses/c1/live', size: const Size(800, 900), settle: false);
    expect(find.byType(UContents), findsNothing);
    final rail = tester.widget<URail>(find.byType(URail));
    expect(rail.destinations.length, 9);
    await tester.pumpWidget(const SizedBox());
    await boot(tester, 'student', '/courses/c1/live', size: const Size(1280, 900), settle: false);
    expect(tester.widgetList(find.byType(SidebarItem)).length, 9); // with exams and settings
    expect(find.text('紀錄'), findsNothing);
  });
}
