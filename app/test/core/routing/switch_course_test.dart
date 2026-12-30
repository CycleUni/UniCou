import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/routing/keyed_route.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/demo/demo_app.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/features/assignments/assignment_editor_page.dart';
import 'package:unicou_app/features/assignments/assignments_tab.dart';
import 'package:unicou_app/features/roster/roster_page.dart';

/// Going from a page to the same page of something else (a notification, a link, the address bar) keeps the Page, and
/// with it the State: it has to start over for the new course (SDD §16.5).
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Iterable<String> missingKeys(List<RouteBase> routes, [String prefix = '']) sync* {
    for (final r in routes) {
      final path = r is GoRoute ? '$prefix/${r.path}' : prefix;
      if (r is GoRoute && path.contains(':') && r.builder != null && r is! KeyedRoute) yield path;
      yield* missingKeys(r is StatefulShellRoute ? [for (final b in r.branches) ...b.routes] : r.routes, path);
    }
  }

  test('every page of something is a KeyedRoute', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(missingKeys(c.read(routerProvider).configuration.routes), isEmpty);
  });

  testWidgets('a course opened over another one shows its own pages, and its tabs stay in it', (tester) async {
    tester.view
      ..physicalSize = const Size(1280, 1000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend = demoBackendFor(const {'lang': 'zh'});
    late Widget app;
    late String other;
    await tester.runAsync(() async {
      app = await demoApp(backend, query: const {'lang': 'zh'});
      final (_, body) = await backend.handle('GET', '/courses', '', null);
      other = [
        for (final c in (body! as Map)['results'] as List)
          if ((c as Map)['id'] != DemoBackend.courseId && c['role'] != 'student') c['id'] as String,
      ].first;
    });
    await tester.pumpWidget(app);
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    final router = ProviderScope.containerOf(tester.element(find.byType(UniCouApp))).read(routerProvider);
    String path() => router.routerDelegate.currentConfiguration.uri.path;
    Future<Element> open<T extends Widget>(String to) async {
      router.go(to);
      await settle();
      return tester.element(find.byType(T));
    }

    const a = '/courses/${DemoBackend.courseId}';
    final b = '/courses/$other';

    final editor = await open<AssignmentEditorPage>('$a/assignments/new');
    expect(await open<AssignmentEditorPage>('$b/assignments/new'), isNot(same(editor)), reason: 'a page above the course');

    final roster = await open<RosterPage>('$a/roster');
    expect(await open<RosterPage>('$b/roster'), isNot(same(roster)), reason: 'a tab');

    // The assignments tab was last open in the first course.
    router.go('$a/assignments');
    await settle();
    router.go('$b/live');
    await settle();
    await tester.tap(find.byKey(const ValueKey('sidebar-作業與考試')));
    await settle();
    expect(path(), '$b/assignments');
    expect(tester.widget<AssignmentsTab>(find.byType(AssignmentsTab)).courseId, other);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
