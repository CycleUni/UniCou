import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/demo/demo_app.dart';
import 'package:unicou_app/demo/demo_exams.dart';
import 'package:unicou_app/demo/demo_welcome.dart';
import 'package:unicou_app/features/auth/teacher_application.dart';
import 'package:unicou_app/features/onboarding/welcome_page.dart';
import 'package:unicou_app/features/onboarding/welcome_scene.dart';

import '../layout/layout_matrix.dart' show loadLayoutFonts;

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  setUpAll(loadLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Uri at(String rest) => Uri.parse('https://unicou.app/demo/$rest');

  /// The demo as main_demo.dart opens it at [rest]; [opened] collects where its buttons go.
  Future<List<String>> boot(WidgetTester tester, String rest) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    final page = at(rest);
    final query = page.queryParameters;
    late Widget app;
    await tester.runAsync(
      () async => app = await demoApp(
        demoBackendFor(query),
        query: query,
        welcome: demoShowsWelcome(page),
        extra: [openDemoProvider.overrideWithValue(opened.add)],
      ),
    );
    await tester.pumpWidget(app);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return opened;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(_key(key));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(_key(key));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  test('only an address without a side and a page opens the welcome page', () {
    for (final rest in ['', '#/', '?lang=en', '?lang=zh#/', '?banner=0', '?as=', '?as=x', '?exam=nope', '#enforceLockdown']) {
      expect(demoShowsWelcome(at(rest)), isTrue, reason: rest);
    }
    for (final rest in [
      '#/home',
      '?lang=zh#/courses/$demoCourseId/live',
      '?as=student',
      '?as=teacher#/',
      '?exam=seb',
      '?exam=tat-en#enforceLockdown',
      '?exam=tat#/',
      '?quit=seb',
      '?quit=seb-en',
    ]) {
      expect(demoShowsWelcome(at(rest)), isFalse, reason: rest);
    }
  });

  test('what the welcome page opens is that side of the demo, on its Home', () {
    for (final role in WelcomeRole.values) {
      for (final english in [false, true]) {
        final page = at(demoRoleQuery(role, english: english, banner: true));
        expect((demoShowsWelcome(page), demoStartPath(page), page.fragment), (false, null, ''));
        final backend = demoBackendFor(page.queryParameters);
        expect((backend.student, backend.english), (role == WelcomeRole.student, english));
      }
    }
    expect(at(demoRoleQuery(WelcomeRole.teacher, english: false, banner: false)).queryParameters['banner'], '0');
  });

  test('starting over leads to the welcome page whichever side was picked, and an exam to its exam', () {
    for (final role in WelcomeRole.values) {
      final query = at(demoRoleQuery(role, english: true, banner: false)).queryParameters;
      expect(demoRestartQuery(query), '?lang=en&banner=0');
      expect(demoShowsWelcome(at(demoRestartQuery(query))), isTrue);
    }
    expect(demoRestartQuery(const {}), '');
    expect(demoRestartQuery(const {'as': 'student'}), '');
    expect(demoRestartQuery(const {'exam': 'tat-en'}), '?exam=tat-en');
  });

  testWidgets('two pages: what UniCou is, then the role, which starts that side', (tester) async {
    final opened = await boot(tester, '');
    expect(find.byType(UniCouApp), findsNothing);
    expect(find.byType(WelcomeScene), findsOneWidget);
    await tap(tester, 'welcome-next');

    // No notifications step between the two, and nothing to start before a role is chosen.
    expect(find.text('你是學生還是教師？'), findsOneWidget);
    await tap(tester, 'welcome-finish');
    expect(opened, isEmpty);

    await tap(tester, 'welcome-role-student');
    await tap(tester, 'welcome-finish');
    // A teacher here agrees to nothing: no account becomes one.
    await tap(tester, 'welcome-role-teacher');
    expect(find.byType(TeacherConsent), findsNothing);
    await tap(tester, 'welcome-finish');
    expect(opened, ['?as=student&lang=zh', '?as=teacher&lang=zh']);

    await tap(tester, 'welcome-back');
    expect(_key('welcome-title'), findsOneWidget);
  });

  testWidgets('in English, and without the strip where the address says so', (tester) async {
    final opened = await boot(tester, '?lang=en&banner=0');
    expect(find.text('Demo mode'), findsNothing);
    await tap(tester, 'welcome-next');
    await tap(tester, 'welcome-role-teacher');
    await tap(tester, 'welcome-finish');
    expect(opened, ['?as=teacher&lang=en&banner=0']);
  });
}
