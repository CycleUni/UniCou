import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/demo/demo_app.dart';
import 'package:unicou_app/demo/demo_exams.dart';
import 'package:unicou_app/demo/demo_frame.dart';
import 'package:unicou_app/demo/demo_welcome.dart';
import 'package:unicou_app/features/auth/teacher_application.dart';
import 'package:unicou_app/features/onboarding/welcome_page.dart';

import '../layout/layout_matrix.dart' show loadLayoutFonts;
import 'demo_app_test.dart' show ideograph, pagesFor;

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  setUpAll(loadLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Uri at(String rest) => Uri.parse('https://unicou.app/demo/$rest');

  /// The demo as main_demo.dart opens it at [rest]; [opened] collects where its buttons go.
  Future<List<String>> boot(
    WidgetTester tester,
    String rest, {
    Size size = const Size(390, 844),
    bool inSeb = false,
    bool inTakeATest = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    final page = at(rest);
    final query = page.queryParameters;
    late Widget app;
    await tester.runAsync(
      () async => app = await demoApp(
        demoBackendFor(query, inSeb: inSeb, inTakeATest: inTakeATest),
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

  test('what the welcome page opens is that side of the demo, and never the welcome page', () {
    for (final role in WelcomeRole.values) {
      for (final english in [false, true]) {
        for (final path in [null, for (final f in demoFeatures(role, english: english)) f.path]) {
          final page = at(demoRoleQuery(role, english: english, banner: true, path: path));
          expect(demoShowsWelcome(page), isFalse, reason: '$page');
          expect(page.fragment, path ?? '/home');
          expect(demoStartPath(page), isNull);
          final backend = demoBackendFor(page.queryParameters);
          expect((backend.student, backend.english), (role == WelcomeRole.student, english));
        }
      }
    }
    expect(at(demoRoleQuery(WelcomeRole.teacher, english: false, banner: false)).queryParameters['banner'], '0');
    expect(demoShowsWelcome(at(demoWelcomeQuery(english: true))), isTrue);
  });

  test('every feature is a page the demo tests walk on that side', () {
    for (final role in WelcomeRole.values) {
      final pages = pagesFor(student: role == WelcomeRole.student);
      final paths = [for (final f in demoFeatures(role, english: false)) f.path];
      expect(paths.where((p) => !pages.contains(p)), isEmpty);
      expect(paths.toSet().length, paths.length);
    }
  });

  testWidgets('two pages: what UniCou is, then the role, which starts that side', (tester) async {
    final opened = await boot(tester, '');
    expect(find.byType(UniCouApp), findsNothing);
    expect(find.text('點名簽到'), findsOneWidget);
    expect(find.text('示範課程與人物皆為虛構，操作內容不會儲存。'), findsOneWidget);
    await tap(tester, 'welcome-next');

    // No notifications step between the two, and nothing to start before a role is chosen.
    expect(find.text('你是學生還是教師？'), findsOneWidget);
    expect(find.text('或直接試一項功能'), findsNothing);
    await tap(tester, 'welcome-finish');
    expect(opened, isEmpty);

    final card = tester.getRect(_key('welcome-role-student'));
    await tap(tester, 'welcome-role-student');
    expect(tester.getRect(_key('welcome-role-student')), card);
    await tap(tester, 'welcome-finish');
    // A teacher here agrees to nothing: no account becomes one.
    await tap(tester, 'welcome-role-teacher');
    expect(find.byType(TeacherConsent), findsNothing);
    await tap(tester, 'welcome-finish');
    expect(opened, ['?as=student&lang=zh#/home', '?as=teacher&lang=zh#/home']);

    await tap(tester, 'welcome-back');
    expect(_key('welcome-title'), findsOneWidget);
  });

  for (final role in WelcomeRole.values) {
    testWidgets('each feature of the ${role.name} opens where it is tried', (tester) async {
      final opened = await boot(tester, '?lang=en&banner=0', size: const Size(320, 568));
      await tap(tester, 'welcome-next');
      await tap(tester, 'welcome-role-${role.name}');
      final features = demoFeatures(role, english: true);
      for (final i in Iterable<int>.generate(features.length)) {
        await tap(tester, 'welcome-feature-${role.name}-$i');
      }
      expect(opened, [for (final f in features) '?as=${role.name}&lang=en&banner=0#${f.path}']);
      for (final t in find.byType(RichText).evaluate()) {
        expect((t.widget as RichText).text.toPlainText(), isNot(matches(ideograph)));
      }
    });
  }

  testWidgets('the strip leads back to the welcome page, in the language of the App', (tester) async {
    for (final (rest, back) in [('?as=student#/home', '?lang=zh'), ('?lang=en#/home', '?lang=en')]) {
      final opened = await boot(tester, rest);
      expect(find.byType(UniCouApp), findsOneWidget);
      // Said by a screen reader too, with a page of the App below it.
      expect(find.semantics.byLabel(demoWelcomeLabels[back.substring('?lang='.length)]!), findsOne);
      await tester.tap(_key('demo-to-welcome'));
      expect(opened, [back]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 11));
    }
  });

  testWidgets('no way back from the welcome page itself, or from an exam browser', (tester) async {
    await boot(tester, '');
    expect(find.text('示範模式'), findsOneWidget);
    expect(_key('demo-to-welcome'), findsNothing);
    for (final (seb, tat) in [(true, false), (false, true)]) {
      await tester.pumpWidget(const SizedBox());
      await boot(tester, '?exam=${seb ? 'seb' : 'tat'}', inSeb: seb, inTakeATest: tat);
      expect(_key('demo-to-welcome'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 11));
    }
  });

  testWidgets('the strip fits a narrow screen with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await boot(tester, '?as=teacher&lang=en#/home', size: const Size(320, 568));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_key('demo-to-welcome')).height, greaterThanOrEqualTo(24));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 11));
  });
}
