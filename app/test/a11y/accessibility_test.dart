import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/time/clock.dart';

import '../features/attendance/check_in_test.dart' as att;
import '../features/exam/exam_answer_test.dart' as exam;
import '../features/home/home_fixtures.dart';
import '../features/timetable/timetable_test.dart' as tt;
import '../helpers/attendance_fixtures.dart';
import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';

/// The WCAG-flavoured guidelines Flutter ships, on the screens a student uses under pressure: sign in, check in and
/// answer an exam. Plus the home and timetable pages at twice the text size, where overflow shows first.
Future<void> expectAccessible(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(textContrastGuideline));
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('login page', (tester) async {
    final handle = tester.ensureSemantics();
    await bootApp(tester, FakeApi({}), location: '/login');
    await expectAccessible(tester);
    handle.dispose();
  });

  testWidgets('login page in dark mode', (tester) async {
    final handle = tester.ensureSemantics();
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await bootApp(tester, FakeApi({}), location: '/login');
    expect(Theme.of(tester.element(find.byType(Scaffold).first)).brightness, Brightness.dark);
    await expectAccessible(tester);
    handle.dispose();
  });

  testWidgets('attendance check-in', (tester) async {
    final handle = tester.ensureSemantics();
    final api = await att.studentApi();
    await att.open(tester, api, liveSheet());
    await expectAccessible(tester);
    handle.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('answering an exam', (tester) async {
    final handle = tester.ensureSemantics();
    final api = await exam.studentApi({});
    await exam.openLive(tester, api, [exam.liveExam()]);
    await expectAccessible(tester);
    handle.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  group('text at 2x', () {
    void scale(WidgetTester tester) {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    testWidgets('home has no overflow', (tester) async {
      scale(tester);
      final api = await signedInApi({
        ...courseRoutes(list: [tt.calculus]),
        'GET /me/home': (o) async => json(homeJson()),
      });
      await bootApp(tester, api, location: '/home', extra: [clockProvider.overrideWithValue(() => mondayMorning)]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('timetable has no overflow', (tester) async {
      scale(tester);
      await tt.openTimetable(tester, [tt.calculus, tt.algebra]);
      expect(tester.takeException(), isNull);
    });
  });
}
