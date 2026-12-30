import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/demo/demo_app.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../layout/layout_matrix.dart' show loadLayoutFonts;

/// Every page of the demo (test/demo/pages.json).
List<String> pagesFor({required bool student}) {
  final all = jsonDecode(File('test/demo/pages.json').readAsStringSync()) as Map<String, dynamic>;
  return [...all['both'] as List, ...all[student ? 'student' : 'teacher'] as List].cast<String>();
}

/// The vertical scroll views a person sees, but not those inside another one, in a field or in the navigation.
List<(ScrollPosition, Rect)> scrollViews(WidgetTester tester) => [
  for (final e in find.byType(Scrollable).hitTestable(at: Alignment.topLeft).evaluate())
    if ((e.widget as Scrollable).axis == Axis.vertical)
      if (!_inside(e))
        ((e as StatefulElement).state as ScrollableState).position.let(
          (p) => (p, (e.renderObject! as RenderBox).localToGlobal(Offset.zero) & (e.renderObject! as RenderBox).size),
        ),
];

bool _inside(Element e) {
  var inside = false;
  e.visitAncestorElements((a) {
    final w = a.widget;
    inside = w is EditableText || w is UPageWheelSkip || (w is Scrollable && w.axis == Axis.vertical);
    return !inside;
  });
  return inside;
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

void main() {
  setUpAll(loadLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final student in [false, true]) {
    testWidgets('every page scrolls at the edge of the window, wherever the wheel turns: ${student ? 'student' : 'teacher'}', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final query = {'lang': 'zh', if (student) 'as': 'student'};
      late Widget app;
      await tester.runAsync(() async => app = await demoApp(demoBackendFor(query), query: query));
      await tester.pumpWidget(app);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final c = ProviderScope.containerOf(tester.element(find.byType(UniCouApp)));
      final problems = <String>[];
      var checked = 0;
      final only = Platform.environment['ONLY'];
      for (final page in pagesFor(student: student)) {
        if (only != null && !page.contains(only)) continue;
        tester.view.physicalSize = const Size(1920, 1080);
        c.read(routerProvider).go('/home');
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        c.read(routerProvider).go(page);
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        // Slides for the wall: nothing of the app around them.
        if (page.contains('projector') || page.endsWith('/live/feedback')) continue;
        final views = scrollViews(tester);
        if (views.isEmpty) {
          problems.add('$page: no scroll view');
          continue;
        }
        final right = views.map((v) => v.$2.right).reduce((a, b) => a > b ? a : b);
        if (right != 1920) problems.add('$page: scrolls up to $right only: ${views.map((v) => v.$2)}');
        // Short, so that most pages have something to scroll; the navigation still has not.
        final sidebar = find.byType(DesktopSidebar).hitTestable().evaluate().isNotEmpty;
        tester.view.physicalSize = Size(1920, sidebar ? 660 : 420);
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final long = [
          for (final v in scrollViews(tester))
            if (v.$1.maxScrollExtent > 1) v,
        ];
        if (long.isEmpty) continue;
        checked++;
        for (final (name, at) in [
          ('left', Offset(sidebar ? DesktopSidebar.width + 6 : 4, 300)),
          ('right', const Offset(1916, 300)),
          ('head', const Offset(900, 60)),
          if (sidebar) ('sidebar', const Offset(100, 640)),
        ]) {
          for (final (p, _) in long) {
            p.jumpTo(0);
          }
          await tester.pump();
          await tester.sendEventToBinding(
            PointerScrollEvent(position: at, scrollDelta: const Offset(0, 50), kind: PointerDeviceKind.mouse),
          );
          await tester.pump();
          if (long.every((v) => v.$1.pixels == 0)) problems.add('$page: the wheel does nothing at $name; ${long.map((v) => v.$2)}');
        }
        for (Object? e = tester.takeException(); e != null; e = tester.takeException()) {
          problems.add('$page: threw ${'$e'.split('\n').take(3).join(' ')}');
        }
      }
      debugDefaultTargetPlatformOverride = null;
      expect(problems, isEmpty, reason: problems.join('\n'));
      if (only == null) expect(checked, greaterThan(student ? 25 : 50));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 11));
    });
  }
}
