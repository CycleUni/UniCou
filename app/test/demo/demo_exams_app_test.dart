import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/demo/demo_app.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/demo/demo_exams.dart';
import 'package:unicou_app/features/exam/exam_fullscreen.dart';
import 'package:unicou_app/features/exam/try_exam.dart';
import 'package:unicou_app/shared/ui/ui.dart';

class _FakeBrowser implements ExamBrowser {
  @override
  bool get supported => true;
  @override
  final ValueNotifier<bool> full = ValueNotifier(false);
  int asked = 0;

  @override
  Future<bool> enter() {
    asked++;
    full.value = true;
    return Future.value(true);
  }
}

const _activities = '/courses/$demoCourseId/activities';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<(ProviderContainer, DemoBackend)> boot(
    WidgetTester tester,
    Map<String, String> query, {
    bool inSeb = false,
    bool inTakeATest = false,
    Future<bool?> Function()? takeATestSecure,
    String opened = '',
    Size size = const Size(1280, 2400),
    List<Override> extra = const [],
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend = demoBackendFor(query, inSeb: inSeb, inTakeATest: inTakeATest, takeATestSecure: takeATestSecure);
    late Widget app;
    await tester.runAsync(() async => app = await demoApp(backend, query: query, opened: opened, extra: extra));
    await tester.pumpWidget(app);
    await frames(tester);
    return (ProviderScope.containerOf(tester.element(find.byType(UniCouApp))), backend);
  }

  Future<void> go(WidgetTester tester, ProviderContainer c, String path) async {
    c.read(routerProvider).go(path);
    await frames(tester);
  }

  /// The question bank lists exams under a view of their own.
  Future<void> goExams(WidgetTester tester, ProviderContainer c) async {
    await go(tester, c, _activities);
    await tester.tap(find.byKey(const ValueKey('bank-exams')));
    await frames(tester);
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 11));
  }

  String at(ProviderContainer c) => c.read(routerProvider).routerDelegate.currentConfiguration.uri.path;
  Finder key(String k) => find.byKey(ValueKey(k));
  Finder tries() => find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('try-exam-'));

  test('an address for an exam, or SEB\'s quit address, is the student\'s', () {
    for (final (query, student, english) in [
      (<String, String>{'exam': 'seb'}, true, false),
      ({'exam': 'tat-en'}, true, true),
      ({'exam': 'fullscreen', 'lang': 'en'}, true, true),
      ({'quit': 'seb'}, true, false),
      ({'quit': 'seb-en'}, true, true),
      ({'exam': 'nope'}, false, false),
      ({'quit': 'x'}, false, false),
      (<String, String>{}, false, false),
    ]) {
      final b = demoBackendFor(query);
      expect((b.student, b.english), (student, english), reason: '$query');
    }
    final here = demoBackendFor({}, page: Uri.parse('http://localhost:8787/demo/'), inSeb: true, inTakeATest: true);
    expect((here.world.page.host, here.world.inSeb, here.world.inTakeATest), ('localhost', true, true));
  });

  test('the SEB files are the demo\'s own', () async {
    final asked = <String>[];
    final adapter = DemoAdapter(
      DemoBackend(),
      staticFile: (path) async {
        asked.add(path);
        return utf8.encode('file');
      },
    );
    final res = await adapter.fetch(RequestOptions(path: 'https://demo.invalid/seb/exam-zh.seb'), null as Stream<Uint8List>?, null);
    expect(res.statusCode, 200);
    expect(asked, ['seb/exam-zh.seb']);
  });

  for (final (name, query, expected) in [
    ('zh', <String, String>{}, '?exam=seb'),
    ('en, without the strip', {'lang': 'en', 'banner': '0'}, '?exam=seb-en&banner=0'),
  ]) {
    testWidgets('the teacher tries an exam as a student: $name', (tester) async {
      final opened = <String>[];
      final (c, _) = await boot(tester, query, extra: [openDemoTabProvider.overrideWithValue(opened.add)]);
      await goExams(tester, c);
      for (final e in DemoExam.values) {
        expect(
          find.descendant(of: key('activity-${e.id}'), matching: key('try-exam-${e.id}')),
          findsOneWidget,
          reason: e.name,
        );
      }
      expect(tries(), findsNWidgets(3));
      await tester.tap(key('try-exam-${DemoExam.seb.id}'));
      await frames(tester);
      expect(opened, [expected]);
      expect(at(c), _activities);
      await tester.tap(find.descendant(of: key('activity-${DemoExam.seb.id}'), matching: find.byType(Icon)).first);
      await frames(tester);
      expect(key('act-play'), findsOneWidget, reason: 'the row still opens the editor');
      await end(tester);
    });
  }

  for (final lang in ['zh', 'en']) {
    testWidgets('the button fits a phone, and gives way to an answer count: $lang', (tester) async {
      final (c, b) = await boot(tester, {'lang': lang}, size: const Size(360, 2400));
      await goExams(tester, c);
      expect(tries(), findsNWidgets(3));
      for (final e in DemoExam.values) {
        final button = tester.getRect(key('try-exam-${e.id}'));
        expect(button.right, lessThanOrEqualTo(360), reason: e.name);
      }
      final title = find.descendant(of: key('activity-${DemoExam.tat.id}'), matching: find.textContaining('Ctrl+Alt+Delete'));
      // In a phone's row the button stands under the title, which keeps the width.
      expect(tester.getRect(title).right, lessThanOrEqualTo(360));
      expect(tester.getRect(title).bottom, lessThan(tester.getRect(key('try-exam-${DemoExam.tat.id}')).top));
      expect(tester.takeException(), isNull);
      await go(tester, c, '/home');
      for (final step in ['open', 'close']) {
        await tester.runAsync(() => b.handle('POST', '/activities/${DemoExam.seb.id}/$step', '', null));
      }
      await goExams(tester, c);
      expect(key('try-exam-${DemoExam.seb.id}'), findsNothing);
      expect(tries(), findsNWidgets(2));
      await end(tester);
    });
  }

  testWidgets('a student is offered nothing to try', (tester) async {
    final (c, _) = await boot(tester, const {'as': 'student'});
    expect(c.read(tryExamProvider)(DemoExam.seb.id), isNull);
    await end(tester);
  });

  testWidgets('full screen is asked for on start, and the paper is covered outside it', (tester) async {
    final browser = _FakeBrowser();
    final (c, _) = await boot(tester, const {'exam': 'fullscreen'}, extra: [examBrowserProvider.overrideWithValue(browser)]);
    await go(tester, c, DemoExam.fullscreen.path);
    await tester.ensureVisible(key('exam-entry-start'));
    await tester.tap(key('exam-entry-start'));
    await frames(tester);
    expect(browser.asked, 1);
    expect(key('exam-fullscreen-cover'), findsNothing);
    browser.full.value = false;
    await frames(tester);
    expect(key('exam-fullscreen-cover'), findsOneWidget);
    await end(tester);
  });

  for (final e in [DemoExam.seb, DemoExam.tat]) {
    testWidgets('a locked exam asks for its program: ${e.name}', (tester) async {
      final (c, _) = await boot(tester, {'exam': e.name});
      await go(tester, c, e.path);
      expect(key('seb-required'), findsOneWidget);
      expect(key('exam-entry'), findsNothing);
      await end(tester);
    });
  }

  for (final param in ['tat', 'tat-en']) {
    testWidgets('inside Take a Test the exam opens, and its title says how to leave: $param', (tester) async {
      final (c, _) = await boot(tester, {'exam': param}, inTakeATest: true, takeATestSecure: () async => true);
      await go(tester, c, DemoExam.tat.path);
      expect(key('seb-required'), findsNothing);
      expect(key('exam-entry'), findsOneWidget);
      expect(find.descendant(of: key('exam-entry'), matching: find.textContaining('Ctrl+Alt+Delete')), findsOneWidget);
      await end(tester);
    });
  }

  testWidgets('inside a Take a Test that has not locked the PC: says so, and the exam opens once it has', (tester) async {
    bool? locked = false;
    final (c, _) = await boot(tester, const {'exam': 'tat'}, inTakeATest: true, takeATestSecure: () async => locked);
    await go(tester, c, DemoExam.tat.path);
    expect(key('tat-waiting'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(key('tat-insecure'), findsOneWidget);
    expect(key('exam-entry'), findsNothing);
    locked = true;
    await tester.pump(const Duration(seconds: 2));
    await frames(tester);
    expect(key('tat-insecure'), findsNothing);
    expect(key('exam-entry'), findsOneWidget);
    await end(tester);
  });

  for (final (param, quit) in [('seb', '?quit=seb'), ('seb-en', '?quit=seb-en')]) {
    testWidgets('inside Safe Exam Browser the exam opens, and back leaves through the quit address: $param', (tester) async {
      final opened = <String>[];
      final (c, _) = await boot(
        tester,
        {'exam': param},
        inSeb: true,
        opened: DemoExam.seb.path,
        extra: [openDemoProvider.overrideWithValue(opened.add)],
      );
      await go(tester, c, DemoExam.seb.path);
      expect(key('seb-required'), findsNothing);
      expect(key('exam-entry'), findsOneWidget);
      await go(tester, c, '/home');
      expect(at(c), DemoExam.seb.path);
      await tester.tap(find.descendant(of: key('exam-page'), matching: find.byType(UBackButton)));
      await frames(tester);
      await tester.tap(key('seb-leave-confirm'));
      await frames(tester);
      expect(opened, [quit]);
      await end(tester);
    });
  }
}
