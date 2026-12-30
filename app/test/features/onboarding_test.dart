/// SDD §22.44: the first-course guide, the sample course, the teacher FAQ and the data badge.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/features/exports/exports_page.dart';
import 'package:unicou_app/features/onboarding/onboarding_card.dart';
import 'package:unicou_app/features/roster/roster_import_page.dart';

import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';

const _card = ValueKey('onboarding-card');

Map<String, dynamic> _sample() => {...courseDetail(title: '範例課程', enabled: false), 'is_sample': true, 'student_count': 0};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a teacher with no course sees the three steps; closing them is remembered', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses');
    expect(find.byKey(_card), findsOneWidget);
    // D34: with no course yet, creating one is the first step; export joins once a course exists.
    // Its button is the empty state's, once on the screen.
    expect(find.byKey(const ValueKey('empty-create-course')), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding-create')), findsNothing);
    for (final step in ['建立課程', '匯入名單', '開第一堂課']) {
      expect(find.text(step), findsOneWidget);
    }
    expect(find.text('匯出成績'), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('onboarding-hide')));
    await tester.tap(find.byKey(const ValueKey('onboarding-hide')));
    await tester.pumpAndSettle();
    expect(find.byKey(_card), findsNothing);
    expect((await SharedPreferences.getInstance()).getBool(onboardingHiddenKey.physical), isTrue);
  });

  testWidgets('closing tells the account; a closed account stays closed; 「?」 brings the guide back', (tester) async {
    final patches = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...courseRoutes(),
      'PATCH /me': (o) async {
        patches.add(bodyOf(o));
        return json({
          ...meJson(),
          'dismissed_hints': ['onboarding'],
        });
      },
    });
    await bootApp(tester, api, location: '/courses');
    // D34: the 「?」 entry is always present for a teacher, guide open or closed.
    expect(find.byKey(const ValueKey('onboarding-show')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('onboarding-hide')));
    await tester.tap(find.byKey(const ValueKey('onboarding-hide')));
    await tester.pumpAndSettle();
    expect(patches.single, {'dismiss_hint': 'onboarding'});
    expect(find.byKey(_card), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('onboarding-show')));
    await tester.tap(find.byKey(const ValueKey('onboarding-show')));
    await tester.pumpAndSettle();
    expect(find.byKey(_card), findsOneWidget);
  });

  testWidgets('an account that closed it on another device does not see it here', (tester) async {
    final api = await signedInApi(
      courseRoutes(),
      me: {
        ...meJson(),
        'dismissed_hints': ['onboarding'],
      },
    );
    await bootApp(tester, api, location: '/courses');
    expect(find.byKey(_card), findsNothing);
    expect(find.byKey(const ValueKey('onboarding-show')), findsOneWidget);
  });

  testWidgets('with one course of their own, a step opens that course', (tester) async {
    final api = await signedInApi(courseRoutes(list: [courseSummary('c1', '微積分')]));
    final c = await bootApp(tester, api, location: '/courses');
    await tester.tap(find.byKey(const ValueKey('onboarding-export')));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/stats/exports');
    expect(find.byType(ExportsPage), findsOneWidget);
  });

  testWidgets('the first step opens the roster import page', (tester) async {
    final api = await signedInApi(courseRoutes(list: [courseSummary('c1', '微積分')]));
    final c = await bootApp(tester, api, location: '/courses');
    await tester.tap(find.byKey(const ValueKey('onboarding-roster')));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/roster/import');
    expect(find.byType(RosterImportPage), findsOneWidget);
  });

  testWidgets('with the guide closed, the FAQ still makes the sample course', (tester) async {
    SharedPreferences.setMockInitialValues({'uc.v1.g.onboarding_hidden': true});
    var posted = 0;
    final api = await signedInApi({
      ...courseRoutes(detail: _sample()),
      'POST /courses/sample': (o) async {
        posted++;
        return json(_sample(), 201);
      },
      'GET /courses/c1/activities': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    final c = await bootApp(tester, api, location: '/help/teacher');
    await tester.tap(find.byKey(const ValueKey('create-sample-course')));
    await pumpFrames(tester);
    expect(posted, 1);
    expect(currentPath(c), '/courses/c1/activities');
  });

  testWidgets('with two courses of their own, the guide is gone', (tester) async {
    final api = await signedInApi(courseRoutes(list: [courseSummary('c1', '微積分'), courseSummary('c2', '物理')]));
    await bootApp(tester, api, location: '/courses');
    expect(find.text('物理'), findsOneWidget);
    expect(find.byKey(_card), findsNothing);
  });

  testWidgets('a student never sees the guide', (tester) async {
    final api = await signedInApi(courseRoutes(), me: meJson(role: 'student'));
    await bootApp(tester, api, location: '/courses');
    expect(find.byKey(_card), findsNothing);
  });

  testWidgets('one tap makes the sample course and opens it', (tester) async {
    var posted = 0;
    final api = await signedInApi({
      ...courseRoutes(detail: _sample()),
      'POST /courses/sample': (o) async {
        posted++;
        return json(_sample(), 201);
      },
      'GET /courses/c1/activities': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    final c = await bootApp(tester, api, location: '/courses');
    await tester.ensureVisible(find.byKey(const ValueKey('create-sample-course')));
    await tester.tap(find.byKey(const ValueKey('create-sample-course')));
    await pumpFrames(tester);
    expect(posted, 1);
    expect(currentPath(c), '/courses/c1/activities');
    expect(find.byKey(const ValueKey('sample-banner')), findsOneWidget);
  });

  testWidgets('the sample banner deletes the course after a confirmation', (tester) async {
    var deleted = 0;
    final api = await signedInApi({
      ...courseRoutes(detail: _sample()),
      'DELETE /courses/c1/sample': (o) async {
        deleted++;
        return json(<String, dynamic>{}, 204);
      },
      'GET /courses/c1/activities': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/activities', settle: false);
    expect(find.byKey(const ValueKey('sample-banner')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('delete-sample')));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await pumpFrames(tester, 30);
    expect(deleted, 1);
    expect(currentPath(c), '/courses');
  });

  testWidgets('the FAQ says so when there is no support address, and shows it when there is', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/help/teacher', size: const Size(390, 3000));
    expect(find.byKey(const ValueKey('faq-no-contact')), findsOneWidget);

    final api2 = await signedInApi(courseRoutes());
    // A new App, not the same one with other overrides.
    await tester.pumpWidget(const SizedBox());
    await bootApp(
      tester,
      api2,
      location: '/help/teacher',
      size: const Size(390, 3000),
      config: const AppConfig(supportEmail: 'help@example.edu'),
    );
    expect(find.text('help@example.edu'), findsOneWidget);
  });

  testWidgets('the course settings badge explains where data goes', (tester) async {
    final api = await signedInApi(
      courseRoutes(detail: courseDetail(role: 'student')),
      me: meJson(role: 'student'),
    );
    await bootApp(tester, api, location: '/courses/c1/settings', settle: false);
    await tester.tap(find.byKey(const ValueKey('data-badge')));
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('data-dialog')), findsOneWidget);
    // Where the data is: the database is Neon's, the files are on Cloudflare (as in the privacy policy).
    expect(find.textContaining('Neon'), findsOneWidget);
    expect(find.textContaining('Cloudflare'), findsOneWidget);
    // No analytics in this build, so none is mentioned.
    expect(find.textContaining('分析服務'), findsNothing);
  });
}
