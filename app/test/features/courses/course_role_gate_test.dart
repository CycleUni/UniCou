import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/features/attendance/attendance_tab.dart';
import 'package:unicou_app/features/courses/course_hub_page.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/courses/courses_repository.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../../helpers/course_fixtures.dart';

Future<void> pump(WidgetTester tester, Widget page, Future<CourseDetail> Function() course) => tester.pumpWidget(
  ProviderScope(
    // ignore: scoped_providers_should_specify_dependencies
    overrides: [courseProvider('c1').overrideWith((ref) => course())],
    child: MaterialApp(
      theme: AppTheme.light(),
      locale: const Locale('zh'),
      localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
      supportedLocales: AppLocalizations.supportedLocales,
      home: page,
    ),
  ),
);

void main() {
  final staffKeys = ['hub-roster', 'hub-alerts', 'hub-settings'];

  testWidgets('hub: while the role loads no entries (neither staff nor student) are listed', (tester) async {
    final never = Completer<CourseDetail>();
    await pump(tester, const CourseHubPage(courseId: 'c1'), () => never.future);
    await tester.pump();
    expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);
    for (final k in [...staffKeys, 'hub-activities', 'hub-stats']) {
      expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
    }
  });

  testWidgets('hub: a failed load shows an error with retry, not the teacher entries; retry lists a student\'s', (tester) async {
    var fail = true;
    await pump(tester, const CourseHubPage(courseId: 'c1'), () async {
      if (fail) throw const AppError(code: 'common.errInternal', status: 500);
      return CourseDetail.fromJson(courseDetail(role: 'student'));
    });
    await tester.pumpAndSettle();
    expect(find.byType(ErrorView), findsOneWidget);
    for (final k in staffKeys) {
      expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
    }
    fail = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hub-attendance-mine')), findsOneWidget);
    expect(find.byKey(const ValueKey('hub-roster')), findsNothing);
  });

  testWidgets('attendance tab: loading shows a skeleton and a failure an error with retry, never the teacher console', (tester) async {
    final done = Completer<void>();
    await pump(tester, const AttendanceTab(courseId: 'c1'), () async {
      await done.future;
      throw const AppError(code: 'common.errInternal', status: 500);
    });
    await tester.pump();
    expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);
    expect(find.byKey(const ValueKey('start-attendance')), findsNothing);
    done.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ErrorView), findsOneWidget);
    expect(find.byKey(const ValueKey('start-attendance')), findsNothing);
  });
}
