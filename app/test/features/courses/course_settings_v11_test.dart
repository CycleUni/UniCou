import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const tall = Size(1280, 2400);

void main() {
  testWidgets('visibility and history switches PATCH only the switch with rev, then show the saved state', (tester) async {
    var visible = true;
    var history = true;
    final bodies = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1': (o) async => json({...courseDetail(), 'visible_to_students': visible, 'student_history_enabled': history}),
      'PATCH /courses/c1': (o) async {
        final b = bodyOf(o);
        bodies.add(b);
        visible = b['visible_to_students'] as bool? ?? visible;
        history = b['student_history_enabled'] as bool? ?? history;
        return json({...courseDetail(rev: 4), 'visible_to_students': visible, 'student_history_enabled': history});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(find.text('課程對學生顯示'), findsOneWidget);
    expect(find.text('學生可查看歷史紀錄'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('visible-to-students')));
    await tester.pumpAndSettle();
    expect(bodies.single, {'rev': 3, 'visible_to_students': false});
    expect(tester.widget<USwitchRow>(find.byKey(const ValueKey('visible-to-students'))).value, isFalse);

    await tester.tap(find.byKey(const ValueKey('student-history')));
    await tester.pumpAndSettle();
    expect(bodies.last, {'rev': 3, 'student_history_enabled': false});
    expect(tester.widget<USwitchRow>(find.byKey(const ValueKey('student-history'))).value, isFalse);
  });

  testWidgets('a concurrent edit (409) on a switch shows the error and reloads the course', (tester) async {
    var loads = 0;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1': (o) async {
        loads++;
        return json(courseDetail());
      },
      'PATCH /courses/c1': (o) async => FakeResponse.error(409, 'common.errConflict'),
    });
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    final before = loads;
    await tester.tap(find.byKey(const ValueKey('student-history')));
    await tester.pumpAndSettle();
    expect(find.text('資料已被其他人修改，請重新載入'), findsOneWidget);
    expect(loads, greaterThan(before));
  });

  testWidgets('delete: the course name must be typed, then DELETE and back to the course list', (tester) async {
    var deleted = false;
    final api = await signedInApi({
      ...courseRoutes(list: [courseSummary('c1', '微積分')]),
      'GET /courses': (o) async => json({
        'results': deleted ? <Object>[] : [courseSummary('c1', '微積分')],
      }),
      'DELETE /courses/c1': (o) async {
        deleted = true;
        return const FakeResponse(204);
      },
    });
    final c = await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('delete-course')));
    await tester.pumpAndSettle();
    expect(find.text('確定要刪除「微積分」嗎？'), findsOneWidget);
    final confirmButton = find.byKey(const ValueKey('delete-course-confirm'));
    expect(tester.widget<UButton>(confirmButton).onPressed, isNull);

    await tester.enterText(find.byKey(const ValueKey('delete-course-name')), '微積');
    await tester.pump();
    expect(tester.widget<UButton>(confirmButton).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('delete-course-name')), '微積分');
    await tester.pump();
    await tester.tap(confirmButton);
    await tester.pumpAndSettle();

    expect(api.calls('DELETE', '/courses/c1'), hasLength(1));
    expect(currentPath(c), '/courses');
    expect(find.text('已刪除課程'), findsOneWidget);
  });

  testWidgets('cancelling the delete dialog sends nothing', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('delete-course')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/courses/c1'), isEmpty);
  });

  testWidgets('delete without a recent sign-in asks to confirm identity, then deletes', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'DELETE /courses/c1': (o) async =>
          o.headers['Authorization'] == 'Bearer at2' ? const FakeResponse(204) : FakeResponse.error(401, 'auth.errRecentSignInRequired'),
      'GET /me/identities': (o) async => json({'identities': <Object>[], 'has_password': true}),
      'POST /auth/reauth': (o) async => json({'access_token': 'at2', 'refresh_token': 'rt2', 'user': meJson()}),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('delete-course')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('delete-course-name')), '微積分');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('delete-course-confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('reauth-dialog')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('reauth-password')), 'pw');
    await tester.tap(find.byKey(const ValueKey('reauth-sso')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/courses/c1'), hasLength(2));
    expect(currentPath(c), '/courses');
  });

  testWidgets('a TA cannot delete the course', (tester) async {
    final api = await signedInApi(courseRoutes(detail: courseDetail(role: 'ta')));
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(find.byKey(const ValueKey('delete-course')), findsNothing);
    expect(find.text('只有主授教師可以刪除課程'), findsOneWidget);
  });

  testWidgets('copy questions: eligible courses only, pick, choose a chapter, POST in list order', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(
        list: [
          courseSummary('c1', '微積分'),
          courseSummary('c2', '線性代數', role: 'ta'),
          courseSummary('c3', '英文', role: 'student'),
        ],
      ),
      // SDD §22.31: the server lists the staff courses of the same school (archived ones too).
      'GET /courses/c1/question-sources': (o) async => json({
        'results': [
          {'id': 'c2', 'title': '線性代數', 'semester': '114-1', 'archived': false},
          {'id': 'c4', 'title': '舊課', 'semester': '113-2', 'archived': true},
        ],
      }),
      'GET /courses/c1/folders': (o) async => json({
        'results': [
          {'id': 'f1', 'name': '第一章', 'sort': 0},
        ],
      }),
      'GET /courses/c2/activities': (o) async => json({
        'results': [activityRow(id: 'a1', title: '矩陣乘法'), activityRow(id: 'a2', title: '行列式'), activityRow(id: 'a3', title: '秩')],
        'next_cursor': null,
      }),
      'POST /courses/c1/copy-activities': (o) async {
        sent = bodyOf(o);
        return json({
          'results': [
            for (final id in sent!['activity_ids'] as List)
              {
                'id': 'new-$id',
                'source_id': id,
                'kind': 'question',
                'title': 't',
                'status': 'draft',
                'folder_id': 'f1',
                'anonymous': false,
                'created_at': 1,
              },
          ],
        }, 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('copy-activities')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<UButton>(find.descendant(of: find.byKey(const ValueKey('copy-submit')), matching: find.byType(UButton))).onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const ValueKey('copy-source')));
    await tester.pumpAndSettle();
    expect(find.text('英文 · 114-1'), findsNothing);
    expect(find.text('舊課 · 113-2 · 已封存'), findsOneWidget);
    await tester.tap(find.text('線性代數 · 114-1').last);
    await tester.pumpAndSettle();
    expect(find.text('矩陣乘法'), findsOneWidget);

    // Ticked out of order; the request follows the list order.
    await tester.tap(find.byKey(const ValueKey('copy-pick-a3')));
    await tester.tap(find.byKey(const ValueKey('copy-pick-a1')));
    await tester.pump();
    expect(find.text('已選 2 題（最多 100 題）'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('copy-folder')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一章').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('複製 2 題'));
    await tester.pumpAndSettle();
    expect(sent, {
      'source_course_id': 'c2',
      'activity_ids': ['a1', 'a3'],
      'folder_id': 'f1',
    });
    expect(find.text('已複製 2 題'), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-source')), findsNothing);
  });

  testWidgets('copy: a source course without questions says so', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(list: [courseSummary('c1', '微積分'), courseSummary('c2', '線性代數')]),
      'GET /courses/c1/question-sources': (o) async => json({
        'results': [
          {'id': 'c2', 'title': '線性代數', 'semester': '114-1', 'archived': false},
        ],
      }),
      'GET /courses/c2/activities': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('copy-activities')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('copy-source')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('線性代數 · 114-1').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('copy-empty')), findsOneWidget);
  });

  testWidgets('course list marks courses hidden from students', (tester) async {
    final api = await signedInApi({
      'GET /courses': (o) async => json({
        'results': [
          {...courseSummary('c1', '微積分'), 'visible_to_students': false},
        ],
      }),
    });
    await bootApp(tester, api, location: '/courses');
    expect(find.textContaining('對學生隱藏'), findsOneWidget);
  });
}
