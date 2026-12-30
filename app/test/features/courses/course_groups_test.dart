import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart' show LanguagePref;
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/layout/section_strip.dart';
import 'package:unicou_app/core/routing/router.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../layout/layout_matrix.dart' show loadLayoutFonts;

const _groups = ['上課', '作業與考試', '公告與討論', '學生與成績', '設定'];
const _widths = [Size(390, 844), Size(800, 900), Size(1280, 900)];

Future<ProviderContainer> _boot(WidgetTester tester, String location, {String role = 'owner', Size size = const Size(390, 844)}) async {
  final api = await signedInApi(
    courseRoutes(detail: courseDetail(role: role)),
    me: meJson(id: role == 'student' ? 's1' : 'u1', role: role == 'student' ? 'student' : 'teacher'),
  );
  final c = await bootApp(tester, api, location: location, size: size, settle: false);
  await pumpFrames(tester);
  return c;
}

String _path(ProviderContainer c) => c.read(routerProvider).routerDelegate.currentConfiguration.last.matchedLocation;

/// The course's own navigation, whatever the window makes of it: a strip, a rail or a sidebar.
(List<String>, int) _nav(WidgetTester tester) {
  for (final w in tester.widgetList(find.byWidgetPredicate((w) => w is UContents || w is URail || w is DesktopSidebar))) {
    final (List<AdaptiveDestination> d, int i) = switch (w) {
      UContents() => (w.destinations, w.selectedIndex),
      URail() => (w.destinations, w.selectedIndex),
      DesktopSidebar() => (w.destinations, w.selectedIndex),
      _ => throw StateError('$w'),
    };
    return ([for (final x in d) x.label], i);
  }
  throw StateError('no navigation');
}

(List<String>, String?)? _strip(WidgetTester tester) {
  final f = find.byType(SectionStrip);
  if (f.evaluate().isEmpty) return null;
  final s = tester.widget<SectionStrip>(f);
  final labels = [for (final d in s.destinations) d.label];
  return (labels, s.selectedIndex == null ? null : labels[s.selectedIndex!]);
}

/// The group's own entry, not the page's words.
Finder _group(String label) => find.byWidgetPredicate((w) => {'nav', 'rail', 'sidebar'}.any((k) => w.key == ValueKey('$k-$label')));

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await pumpFrames(tester);
}

void main() {
  for (final size in _widths) {
    final at = '${size.width.round()} px';

    testWidgets('$at: staff see five groups in order', (tester) async {
      for (final role in ['owner', 'ta']) {
        await _boot(tester, '/courses/c1/live', role: role, size: size);
        expect(_nav(tester).$1, _groups, reason: role);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('$at: every tab selects its group and its strip entry', (tester) async {
      const teach = ['課堂互動', '點名'];
      const work = ['作業', '題目與考卷'];
      const news = ['公告', '討論'];
      const expected = {
        'live': (0, teach, '課堂互動'),
        'attendance': (0, teach, '點名'),
        'assignments': (1, work, '作業'),
        'activities': (1, work, '題目與考卷'),
        // A students' tab, still reachable by its address.
        'exams': (1, work, null),
        'announcements': (2, news, '公告'),
        'discussions': (2, news, '討論'),
        'hub': (3, null, null),
        'roster': (3, null, null),
        'stats': (3, null, null),
        'settings': (4, null, null),
      };
      for (final MapEntry(key: tab, value: (group, strip, on)) in expected.entries) {
        await _boot(tester, '/courses/c1/$tab', size: size);
        expect(_nav(tester).$2, group, reason: tab);
        final s = _strip(tester);
        expect(s?.$1, strip, reason: tab);
        expect(s?.$2, on, reason: tab);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('$at: pressing a group opens its first page, whatever was open in it', (tester) async {
      final c = await _boot(tester, '/courses/c1/attendance', size: size);
      for (final (group, tab) in [
        ('上課', 'live'),
        ('公告與討論', 'announcements'),
        ('作業與考試', 'assignments'),
        ('學生與成績', 'hub'),
        ('設定', 'settings'),
      ]) {
        await _tap(tester, _group(group));
        expect(_path(c), '/courses/c1/$tab', reason: group);
      }
      await _tap(tester, _group('作業與考試'));
      await _tap(tester, find.byKey(const ValueKey('strip-題目與考卷')));
      expect(_path(c), '/courses/c1/activities');
      await _tap(tester, _group('設定'));
      await _tap(tester, _group('作業與考試'));
      expect(_path(c), '/courses/c1/assignments');
    });

    testWidgets('$at: back from the roster and the statistics returns to the list, from the others to the courses', (tester) async {
      for (final tab in ['roster', 'stats']) {
        final c = await _boot(tester, '/courses/c1/$tab', size: size);
        await _tap(tester, find.byKey(const ValueKey('back-to-courses')));
        expect(_path(c), '/courses/c1/hub', reason: tab);
        await tester.pumpWidget(const SizedBox());
      }
      for (final tab in ['live', 'activities', 'discussions', 'hub', 'settings']) {
        final c = await _boot(tester, '/courses/c1/$tab', size: size);
        await _tap(tester, find.byKey(const ValueKey('back-to-courses')));
        expect(_path(c), '/courses', reason: tab);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets("$at: a student's course has no groups and no strip", (tester) async {
      await _boot(tester, '/courses/c1/attendance', role: 'student', size: size);
      expect(_nav(tester).$1, [
        '即時',
        if (size.width >= 600) '題目',
        '點名',
        '作業',
        '考試',
        '公告',
        '討論',
        if (size.width >= 600) ...['統計', '設定'] else '紀錄',
      ]);
      expect(_strip(tester), isNull);
    });
  }

  testWidgets('the strip switches the page and says which one is open', (tester) async {
    final semantics = tester.ensureSemantics();
    final c = await _boot(tester, '/courses/c1/live');
    await _tap(tester, find.byKey(const ValueKey('strip-點名')));
    expect(_path(c), '/courses/c1/attendance');
    expect(
      tester.getSemantics(find.byKey(const ValueKey('strip-點名'))),
      isSemantics(label: '點名', isButton: true, isSelected: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  // The role is not known yet: the old rule, not the staff's.
  testWidgets('back while the course is still being read leaves the course on a wide window', (tester) async {
    final never = Completer<FakeResponse>();
    final api = await signedInApi({...courseRoutes(), 'GET /courses/c1': (o) => never.future}, me: meJson(id: 's1', role: 'student'));
    final c = await bootApp(tester, api, location: '/courses/c1/stats', size: _widths.last, settle: false);
    await pumpFrames(tester);
    await _tap(tester, find.byKey(const ValueKey('back-to-courses')));
    expect(_path(c), '/courses');
    never.complete(json(courseDetail(role: 'student')));
    await pumpFrames(tester);
  });

  testWidgets("a student's statistics keep their name whatever the address asks for", (tester) async {
    await _boot(tester, '/courses/c1/stats?view=grades', role: 'student');
    expect(tester.widget<Text>(find.byKey(const ValueKey('course-title')).first).data, '統計');
  });

  testWidgets('the strip counts are read out', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/badges': (o) async => json({'announcements': 2, 'assignments': null, 'discussions': 0}),
    });
    await bootApp(tester, api, location: '/courses/c1/discussions', settle: false);
    await pumpFrames(tester);
    expect(tester.getSemantics(find.byKey(const ValueKey('strip-公告'))), isSemantics(label: '公告, 2', isButton: true));
    semantics.dispose();
  });

  group('English', () {
    setUpAll(loadLayoutFonts);

    Future<void> english(WidgetTester tester, String location, Size size, double scale) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final api = await signedInApi(courseRoutes());
      api.language = LanguagePref.en;
      await bootApp(tester, api, location: location, size: size, settle: false);
      await pumpFrames(tester, 20);
    }

    for (final (width, scale) in [(768.0, 1.0), (768.0, 2.0), (1000.0, 1.0), (1000.0, 1.3), (1280.0, 1.3)]) {
      testWidgets('${width.round()} px, text x$scale: no group name is cut, in whole words', (tester) async {
        await english(tester, '/courses/c1/settings', Size(width, 1000), scale);
        for (final name in ['In class', 'Assignments & exams', 'News & discussion', 'Students & grades', 'Settings']) {
          final p = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.descendant(of: _group(name), matching: find.text(name)),
              matching: find.byType(RichText),
            ),
          );
          expect(p.didExceedMaxLines, isFalse, reason: name);
          for (final m in RegExp('[A-Za-z]+').allMatches(name)) {
            final boxes = p.getBoxesForSelection(TextSelection(baseOffset: m.start, extentOffset: m.end));
            expect(boxes.map((b) => b.top.round()).toSet(), hasLength(1), reason: '$name: ${m[0]}');
          }
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('320 px, large text: the open page is in sight on the strip', (tester) async {
      await english(tester, '/courses/c1/activities', const Size(320, 700), 2);
      final r = tester.getRect(find.byKey(const ValueKey('strip-Questions & exams')));
      expect(r.right, lessThanOrEqualTo(320));
    });
  });
}
