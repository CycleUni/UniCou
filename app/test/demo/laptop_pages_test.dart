import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/demo/demo_app.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../layout/layout_matrix.dart' show loadLayoutFonts;
import 'wide_pages_test.dart' show pagesFor;

/// What a page gets on a MacBook: the Mac app's first window (1200x800 less its title bar), and a browser window filling the
/// screen of a 13, 14 and 16 inch one at its default scaling. All lie between the 1200 breakpoint and the 1920 of
/// wide_pages_test.dart, where the sidebar is at its widest and the page at its narrowest.
const _windows = [Size(1200, 772), Size(1440, 790), Size(1512, 823), Size(1728, 950)];

/// The table of twelve columns: under its longer English headings it scrolls sideways in these windows. Every other table, and this
/// one in Chinese, shows all of its columns.
bool _mayScrollSideways(String lang, String page) => lang == 'en' && page.endsWith('/stats');

void main() {
  setUpAll(loadLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final lang in ['zh', 'en']) {
    for (final student in [false, true]) {
      testWidgets('every page fits the windows of a MacBook: $lang ${student ? 'student' : 'teacher'}', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        tester.view
          ..physicalSize = _windows.first
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final query = {'lang': lang, if (student) 'as': 'student'};
        late Widget app;
        await tester.runAsync(() async => app = await demoApp(demoBackendFor(query), query: query));
        Future<void> pump(int times) async {
          for (var i = 0; i < times; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await tester.pumpWidget(app);
        await pump(20);
        final router = ProviderScope.containerOf(tester.element(find.byType(UniCouApp))).read(routerProvider);
        final problems = <String>[];
        var tables = 0;
        for (final page in pagesFor(student: student)) {
          router.go('/home');
          await pump(8);
          router.go(page);
          await pump(20);
          for (final window in _windows) {
            final at = '$page at ${window.width.toInt()}x${window.height.toInt()}';
            tester.view.physicalSize = window;
            await pump(3);
            for (Object? e = tester.takeException(); e != null; e = tester.takeException()) {
              problems.add('$at: threw ${'$e'.split('\n').take(3).join(' ')}');
            }
            if (_mayScrollSideways(lang, page)) continue;
            for (final table in find.byType(UTable).evaluate()) {
              tables++;
              final across = tester.state<ScrollableState>(
                find.descendant(of: find.byWidget(table.widget), matching: find.byType(Scrollable)).first,
              );
              final cut = across.position.maxScrollExtent;
              if (cut > 1) problems.add('$at: ${cut.toStringAsFixed(0)} px of a table are cut off');
            }
          }
        }
        debugDefaultTargetPlatformOverride = null;
        expect(problems, isEmpty, reason: problems.join('\n'));
        if (!student) expect(tables, greaterThan(0));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 11));
      });
    }
  }
}
