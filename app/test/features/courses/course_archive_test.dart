import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const tall = Size(1280, 2400);

final archivedAt = DateTime(2025, 6, 30, 12).millisecondsSinceEpoch;

Routes announcementRoutes() => {
  'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0}),
};

void main() {
  testWidgets('course list → archived courses lists GET /courses?archived=true with semester and date; a row opens the course', (
    tester,
  ) async {
    final api = await signedInApi({
      ...courseRoutes(detail: {...courseDetail(), 'archived_at': archivedAt}),
      'GET /courses': (o) async => json({
        'results': o.queryParameters['archived'] == 'true'
            ? [
                {...courseSummary('c1', '微積分'), 'archived_at': archivedAt},
              ]
            : [courseSummary('c2', '線性代數')],
      }),
    });
    final c = await bootApp(tester, api, location: '/courses');
    expect(find.text('線性代數'), findsOneWidget);
    expect(find.text('微積分'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('go-archived')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/archived');
    expect(find.text('封存的課程'), findsOneWidget);
    expect(find.text('微積分'), findsOneWidget);
    // The term's heading, and the course's own line.
    expect(find.byKey(const ValueKey('archived-term-114-1')), findsOneWidget);
    expect(find.textContaining('114-1'), findsNWidgets(2));
    expect(find.textContaining('封存於 2025/6/30'), findsOneWidget);
    expect(api.requests.where((r) => r.path == '/courses' && r.queryParameters['archived'] == 'true'), hasLength(1));

    await tester.tap(find.byKey(const ValueKey('archived-c1')));
    await pumpFrames(tester);
    expect(currentPath(c), startsWith('/courses/c1/'));
    expect(find.byKey(const ValueKey('archived-banner')), findsOneWidget);
  });

  testWidgets('archived page: one heading per term, in the order the server sends (newest term first)', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses': (o) async => json({
        'results': [
          {...courseSummary('a', '微積分', semester: '115-1'), 'archived_at': archivedAt},
          {...courseSummary('b', '線性代數', semester: '115-1'), 'archived_at': archivedAt},
          {...courseSummary('c', '統計', semester: '114-2'), 'archived_at': archivedAt},
          {...courseSummary('d', '讀書會', semester: null), 'archived_at': archivedAt},
        ],
      }),
    });
    await bootApp(tester, api, location: '/courses/archived', size: tall);
    final headings = [
      for (final t in ['115-1', '114-2', '']) find.byKey(ValueKey('archived-term-$t')),
    ];
    for (final h in headings) {
      expect(h, findsOneWidget);
    }
    expect(find.text('未分學期'), findsOneWidget);
    double y(Finder f) => tester.getTopLeft(f).dy;
    expect(y(headings[0]), lessThan(y(find.byKey(const ValueKey('archived-b')))));
    expect(y(find.byKey(const ValueKey('archived-b'))), lessThan(y(headings[1])));
    expect(y(headings[1]), lessThan(y(find.byKey(const ValueKey('archived-c')))));
    expect(y(find.byKey(const ValueKey('archived-c'))), lessThan(y(headings[2])));
  });

  testWidgets('archived page: deep link and empty state', (tester) async {
    final api = await signedInApi(courseRoutes());
    final c = await bootApp(tester, api, location: '/courses/archived');
    expect(currentPath(c), '/courses/archived');
    expect(find.byKey(const ValueKey('archived-empty')), findsOneWidget);
    expect(find.text('沒有封存的課程'), findsOneWidget);
  });

  testWidgets('owner archives: confirm explains, POST archive, back to the course list with a snackbar', (tester) async {
    var archived = false;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses': (o) async => json({
        'results': (o.queryParameters['archived'] == 'true') == archived ? [courseSummary('c1', '微積分')] : <Object>[],
      }),
      'POST /courses/c1/archive': (o) async {
        archived = true;
        return json({...courseDetail(), 'archived_at': archivedAt});
      },
    });
    final c = await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(find.byKey(const ValueKey('archived-banner')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('archive-course')));
    await tester.pumpAndSettle();
    expect(find.text('封存「微積分」？'), findsOneWidget);
    expect(find.textContaining('轉為唯讀'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/archive'), hasLength(1));
    expect(currentPath(c), '/courses');
    expect(find.text('已封存課程'), findsOneWidget);
    expect(find.byKey(const ValueKey('courses-empty')), findsOneWidget);
  });

  testWidgets('cancelling the archive dialog sends nothing', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('archive-course')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/archive'), isEmpty);
  });

  testWidgets('owner restores from settings: POST unarchive, stays in the course, banner goes away', (tester) async {
    var archived = true;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1': (o) async => json({...courseDetail(), 'archived_at': archived ? archivedAt : null}),
      'POST /courses/c1/unarchive': (o) async {
        archived = false;
        return json({...courseDetail(), 'archived_at': null});
      },
    });
    final c = await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(find.byKey(const ValueKey('archived-banner')), findsOneWidget);
    expect(find.byKey(const ValueKey('archive-course')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('unarchive-course')));
    await tester.pumpAndSettle();
    expect(find.text('取消封存「微積分」？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    expect(api.calls('POST', '/courses/c1/unarchive'), hasLength(1));
    expect(currentPath(c), '/courses/c1/settings');
    expect(find.text('已取消封存'), findsOneWidget);
    expect(find.byKey(const ValueKey('archived-banner')), findsNothing);
    expect(find.byKey(const ValueKey('archive-course')), findsOneWidget);
  });

  testWidgets('student in an archived course sees the read-only banner without a restore button', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(
        detail: {
          ...courseDetail(role: 'student'),
          'archived_at': archivedAt,
        },
      ),
      ...announcementRoutes(),
    }, me: meJson(role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/announcements');
    expect(find.byKey(const ValueKey('archived-banner')), findsOneWidget);
    expect(find.text('此課程已封存，僅供檢視'), findsOneWidget);
    expect(find.byKey(const ValueKey('banner-unarchive')), findsNothing);
  });

  testWidgets('owner in an archived course: banner with restore, no new announcement', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(detail: {...courseDetail(), 'archived_at': archivedAt}),
      ...announcementRoutes(),
      'POST /courses/c1/unarchive': (o) async => json({...courseDetail(), 'archived_at': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/announcements');
    expect(find.text('此課程已封存，僅供檢視'), findsOneWidget);
    expect(find.byKey(const ValueKey('banner-unarchive')), findsOneWidget);
    expect(find.byKey(const ValueKey('ann-new')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('banner-unarchive')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await pumpFrames(tester);
    expect(api.calls('POST', '/courses/c1/unarchive'), hasLength(1));
    expect(find.text('已取消封存'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('an active course has no banner and keeps its create actions', (tester) async {
    final api = await signedInApi({...courseRoutes(), ...announcementRoutes()});
    await bootApp(tester, api, location: '/courses/c1/announcements');
    expect(find.byKey(const ValueKey('archived-banner')), findsNothing);
    expect(find.byKey(const ValueKey('ann-empty-new')), findsOneWidget);
  });

  testWidgets('a TA cannot archive the course', (tester) async {
    final api = await signedInApi(courseRoutes(detail: courseDetail(role: 'ta')));
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(find.byKey(const ValueKey('archive-course')), findsNothing);
    expect(find.text('僅主授教師可封存課程'), findsOneWidget);
  });

  testWidgets('a TA in an archived course gets no restore button', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(
        detail: {
          ...courseDetail(role: 'ta'),
          'archived_at': archivedAt,
        },
      ),
      ...announcementRoutes(),
    });
    await bootApp(tester, api, location: '/courses/c1/announcements');
    expect(find.byKey(const ValueKey('archived-banner')), findsOneWidget);
    expect(find.byKey(const ValueKey('banner-unarchive')), findsNothing);
  });

  testWidgets('archived while open: course.archived + close 4010 reloads the course and shows the banner', (tester) async {
    var archived = false;
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      'GET /courses/c1': (o) async => json({...courseDetail(role: 'student'), 'archived_at': archived ? archivedAt : null}),
    }, me: meJson(role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('archived-banner')), findsNothing);

    archived = true;
    api.live.last.push('course.archived', seq: 2, data: {'course_id': 'c1'});
    await tester.pump();
    api.live.last.serverClose(4010);
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('archived-banner')), findsOneWidget);
    expect(find.text('已刪除課程'), findsNothing);
  });

  testWidgets('a write refused with 409 courses.errArchived shows the translated message (join)', (tester) async {
    final api = await signedInApi({
      'POST /courses/join': (o) async => FakeResponse.error(409, 'courses.errArchived'),
    }, me: meJson(role: 'student'));
    await bootApp(tester, api, location: '/courses/join');
    await tester.enterText(find.byKey(const ValueKey('join-code')), 'ABC123');
    await tester.pump();
    await tester.tap(find.widgetWithText(UButton, '加入'));
    await tester.pumpAndSettle();
    expect(find.text('課程已封存，無法進行此操作'), findsOneWidget);
  });

  testWidgets('student leaves: settings page → confirm → POST leave, back to the course list with a snackbar', (tester) async {
    var left = false;
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      ...announcementRoutes(),
      'GET /courses': (o) async => json({
        'results': left || o.queryParameters['archived'] == 'true' ? <Object>[] : [courseSummary('c1', '微積分')],
      }),
      'POST /courses/c1/leave': (o) async {
        left = true;
        return const FakeResponse(204);
      },
    }, me: meJson(role: 'student'));
    final c = await bootApp(tester, api, location: '/courses/c1/settings');
    // One action: no "…" menu, a danger button on the student's settings page.
    expect(find.byKey(const ValueKey('course-menu')), findsNothing);
    // It stands under the course's details, not alone in a card of its own.
    expect(find.ancestor(of: find.byKey(const ValueKey('leave-course')), matching: find.widgetWithText(UCard, '課程資訊')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leave-course')));
    await tester.pumpAndSettle();
    expect(find.textContaining('之後可使用加課碼重新加入'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/leave'), hasLength(1));
    expect(currentPath(c), '/courses');
    expect(find.text('已退出課程'), findsOneWidget);
    expect(find.text('微積分'), findsNothing);
  });

  testWidgets('a student can leave an archived course too; staff get no leave button', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(
        detail: {
          ...courseDetail(role: 'student'),
          'archived_at': archivedAt,
        },
      ),
      ...announcementRoutes(),
    }, me: meJson(role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/settings');
    expect(find.byKey(const ValueKey('leave-course')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    final staff = await signedInApi({...courseRoutes(), ...announcementRoutes()});
    await bootApp(tester, staff, location: '/courses/c1/settings');
    expect(find.byKey(const ValueKey('leave-course')), findsNothing);
    expect(find.byKey(const ValueKey('edit-course')), findsOneWidget);
  });
}
