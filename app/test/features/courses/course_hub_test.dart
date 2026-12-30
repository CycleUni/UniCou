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

  testWidgets('student phone: back from the course settings returns to records', (tester) async {
    final c = await boot(tester, 'student', '/courses/c1/hub');
    await tester.tap(find.byKey(const ValueKey('hub-settings')));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('back-to-courses')));
    await pumpFrames(tester);
    expect(path(c), '/courses/c1/hub');
  });

  testWidgets('student on stats: hub slot selected', (tester) async {
    await boot(tester, 'student', '/courses/c1/stats');
    expect(tester.widget<UContents>(find.byType(UContents)).selectedIndex, 6);
  });

  // The staff's list 學生與成績, the same at every width.
  const staffEntries = [
    ('roster', '學生名單', '加入、匯入學生，管理助教', '/courses/c1/roster'),
    ('groups', '分組', '分組作答與同儕互評使用', '/courses/c1/roster/groups'),
    ('attendance', '出缺席統計', '每位學生的出席、遲到與缺席', '/courses/c1/stats/attendance'),
    ('alerts', '學習預警', '需要關懷的學生', '/courses/c1/stats/alerts'),
    ('grades', '平時成績', '設定權重，查看總分', '/courses/c1/stats?view=grades'),
    ('stats', '作答統計', '答題率、答對率與課後報告', '/courses/c1/stats'),
    ('exports', '匯出', '下載 CSV 或 Excel', '/courses/c1/stats/exports'),
  ];

  for (final size in [const Size(390, 844), const Size(1280, 900)]) {
    testWidgets('staff at ${size.width.round()} px: the list says what each page is for', (tester) async {
      await boot(tester, 'owner', '/courses/c1/hub', size: size);
      final last = <double, double>{};
      for (final (key, name, line, _) in staffEntries) {
        final row = find.byKey(ValueKey('hub-$key'));
        expect(
          find.descendant(of: row, matching: find.text(name)),
          findsOneWidget,
          reason: key,
        );
        expect(
          find.descendant(of: row, matching: find.text(line)),
          findsOneWidget,
          reason: key,
        );
        // In this order down each column.
        final at = tester.getTopLeft(row);
        expect(at.dy, greaterThan(last[at.dx] ?? 0), reason: key);
        last[at.dx] = at.dy;
      }
      // They have groups of their own.
      expect(find.byKey(const ValueKey('hub-activities')), findsNothing);
      expect(find.byKey(const ValueKey('hub-settings')), findsNothing);
    });

    testWidgets('staff at ${size.width.round()} px: each entry opens its page, and back returns to the list', (tester) async {
      for (final (key, name, _, address) in staffEntries) {
        final c = await boot(tester, 'owner', '/courses/c1/hub', size: size);
        await tester.tap(find.byKey(ValueKey('hub-$key')));
        await pumpFrames(tester);
        final config = c.read(routerProvider).routerDelegate.currentConfiguration;
        expect(path(c), Uri.parse(address).path, reason: key);
        if (key == 'grades' || key == 'roster' || key == 'stats') {
          expect('${config.uri}', address);
          expect(_courseTitle(tester), name);
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(find.byType(UBackButton).last);
        }
        await pumpFrames(tester);
        expect(path(c), '/courses/c1/hub', reason: key);
        expect(_courseTitle(tester), '微積分');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets("a student's hub entries navigate to the existing paths", (tester) async {
    for (final MapEntry(key: k, value: p) in {
      'hub-activities': '/courses/c1/hub/activities',
      'hub-stats': '/courses/c1/hub/stats',
      'hub-attendance-mine': '/courses/c1/attendance/mine',
    }.entries) {
      final c = await boot(tester, 'student', '/courses/c1/hub');
      await tester.tap(find.byKey(ValueKey(k)));
      await pumpFrames(tester);
      expect(path(c), p, reason: k);
      await tester.pumpWidget(const SizedBox());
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

  testWidgets('a student on a wide screen keeps every tab and no hub', (tester) async {
    await boot(tester, 'student', '/courses/c1/live', size: const Size(1280, 900), settle: false);
    expect(tester.widgetList(find.byType(SidebarItem)).length, 9); // with exams and settings
    expect(find.text('紀錄'), findsNothing);
  });

  testWidgets('staff: students first, then results; beside each other on a computer, the arrow by its words', (tester) async {
    Offset at(String text) => tester.getTopLeft(find.text(text));
    for (final (size, beside) in [(const Size(390, 844), false), (const Size(1280, 900), true)]) {
      final api = await signedInApi(courseRoutes());
      await bootApp(tester, api, location: '/courses/c1/hub', size: size);
      expect(at('學生').dy == at('成績與統計').dy, beside);
      expect(find.byKey(const ValueKey('hub-alerts')), findsOneWidget);
      if (beside) expect(tester.getSize(find.byKey(const ValueKey('hub-roster'))).width, lessThan(500));
    }
  });
}
