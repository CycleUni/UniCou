import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/push/push_messaging.dart';
import 'package:unicou_app/core/push/push_service.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/fake_push.dart';

/// SDD §22.33: a student applies to be a teacher; the school's admins approve or turn it down.

const _school = {'id': 's1', 'name': '示範大學'};

Map<String, dynamic> _app({String status = 'pending', String? reason, Map<String, dynamic>? school = _school}) => {
  'id': 'a1',
  'school': school,
  'status': status,
  'reject_reason': reason,
  'closed_via': status == 'pending' ? null : 'admin',
  'created_at': DateTime(2026, 12, 1, 9).millisecondsSinceEpoch,
  'reviewed_at': status == 'pending' ? null : DateTime(2026, 12, 2, 10).millisecondsSinceEpoch,
  'updated_at': DateTime(2026, 12, 1, 9).millisecondsSinceEpoch,
};

Map<String, dynamic> _state(String status, [Map<String, dynamic>? app]) => {'status': status, 'application': app};

Map<String, dynamic> _student([Map<String, dynamic>? application]) => {
  ...meJson(role: 'student', name: '林同學'),
  'teacher_application': ?application,
};

Routes _schools() => {
  'GET /schools': (o) async => json({
    'results': [
      _school,
      {'id': 's2', 'name': '其他大學'},
    ],
  }),
};

/// Past the account page's two confirmations: the tick, then the dialog.
Future<void> _agree(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('teacher-consent-tick')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('become-teacher-continue')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('"become a teacher", confirmed twice, sends it (no form, no school question) and the account is a teacher at once', (
    tester,
  ) async {
    final sent = <Map<String, dynamic>>[];
    var me = _student();
    final api = await signedInApi({
      ..._schools(),
      'POST /me/teacher-application': (o) async {
        sent.add(bodyOf(o));
        me = {...meJson(role: 'teacher', name: '林同學'), 'teacher_application': _state('approved', _app(status: 'approved'))};
        return json(_state('approved', _app(status: 'approved')), 201);
      },
    }, me: me);
    api.routes['GET /me'] = (o) async => json(me);
    final c = await bootApp(tester, api, location: '/me/profile');
    await _scrollTo(tester, find.byKey(const ValueKey('teacher-apply')));
    await tester.tap(find.byKey(const ValueKey('teacher-apply')));
    await tester.pumpAndSettle();
    // Two confirmations come before anything is sent: the consequences and a tick, then a dialog.
    expect(sent, isEmpty);
    expect(find.textContaining('30 天'), findsOneWidget);
    expect(tester.widget<UButton>(find.byKey(const ValueKey('become-teacher-continue'))).onPressed, isNull);
    await _agree(tester);
    expect(find.byKey(const ValueKey('teacher-apply-form')), findsNothing);
    expect(sent, [
      {'school_id': null},
    ]);
    expect(find.text('教師身分已啟用，現在可建立課程'), findsOneWidget);
    expect((c.read(authStateProvider) as SignedIn).role, GlobalRole.teacher);
    expect(find.byKey(const ValueKey('teacher-application')), findsNothing);
  });

  testWidgets('already waiting (409): the error shows under the row', (tester) async {
    final api = await signedInApi({
      ..._schools(),
      'POST /me/teacher-application': (o) async => FakeResponse.error(409, 'users.errTeacherApplicationPending'),
    }, me: _student());
    await bootApp(tester, api, location: '/me/profile');
    await _scrollTo(tester, find.byKey(const ValueKey('teacher-apply')));
    await tester.tap(find.byKey(const ValueKey('teacher-apply')));
    await tester.pumpAndSettle();
    await _agree(tester);
    expect(find.text('你已有一筆審核中的教師申請，請等候結果或先撤回'), findsOneWidget);
  });

  testWidgets('cancelling either confirmation sends nothing', (tester) async {
    final api = await signedInApi(_schools(), me: _student());
    await bootApp(tester, api, location: '/me/profile');
    await _scrollTo(tester, find.byKey(const ValueKey('teacher-apply')));
    await tester.tap(find.byKey(const ValueKey('teacher-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('become-teacher-dialog')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('teacher-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('teacher-consent-tick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('become-teacher-continue')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('become-teacher-dialog')), findsOneWidget);
    expect(api.calls('POST', '/me/teacher-application'), isEmpty);
  });

  testWidgets('pending: the application and its status show; withdrawing asks first', (tester) async {
    var withdrawn = 0;
    final api = await signedInApi({
      ..._schools(),
      'DELETE /me/teacher-application': (o) async {
        withdrawn++;
        return json(_state('none', _app(status: 'withdrawn')));
      },
    }, me: _student(_state('pending', {..._app(), 'unit_title': '資工系 講師', 'note': '想開程式設計'})));
    final c = await bootApp(tester, api, location: '/me');
    // The menu carries the notice.
    expect(find.byKey(const ValueKey('teacher-notice-pending')), findsOneWidget);

    c.read(routerProvider).go('/me/profile');
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const ValueKey('teacher-apply-withdraw')));
    expect(find.text('教師申請審核中'), findsOneWidget);
    expect(find.text('2026/12/1 09:00 送出'), findsOneWidget);
    expect(find.textContaining('示範大學'), findsOneWidget);
    // Fields an older server may still send are not shown.
    expect(find.textContaining('資工系 講師'), findsNothing);
    expect(find.textContaining('想開程式設計'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('teacher-apply-withdraw')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(withdrawn, 0);

    await tester.tap(find.byKey(const ValueKey('teacher-apply-withdraw')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(withdrawn, 1);
    expect(find.text('已撤回教師申請'), findsOneWidget);
    expect((c.read(authStateProvider) as SignedIn).teacherApplication.status, TeacherApplicationStatus.none);
    expect(find.byKey(const ValueKey('teacher-apply')), findsOneWidget);
  });

  testWidgets('rejected: the reason and time show; editing pre-fills the school and applies again', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ..._schools(),
      'POST /me/teacher-application': (o) async {
        sent.add(bodyOf(o));
        return json(_state('pending', _app()), 201);
      },
    }, me: _student(_state('rejected', _app(status: 'rejected', reason: '請附上系所名稱'))));
    final c = await bootApp(tester, api, location: '/me');
    expect(find.byKey(const ValueKey('teacher-notice-rejected')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('teacher-notice-rejected')));
    await tester.pumpAndSettle();
    expect(topPath(c), '/me/profile');

    await _scrollTo(tester, find.byKey(const ValueKey('teacher-apply-reapply')));
    expect(find.text('退回理由：請附上系所名稱'), findsOneWidget);
    expect(find.text('2026/12/2 10:00 審核'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('teacher-apply-reapply')));
    await tester.pumpAndSettle();
    // Pre-filled from the last application.
    expect(find.descendant(of: find.byKey(const ValueKey('teacher-apply-school')), matching: find.text('示範大學')), findsOneWidget);
    await _scrollTo(tester, find.byKey(const ValueKey('teacher-apply-submit')));
    await tester.tap(find.byKey(const ValueKey('teacher-apply-submit')));
    await tester.pumpAndSettle();
    expect(sent, [
      {'school_id': 's1'},
    ]);
    expect((c.read(authStateProvider) as SignedIn).teacherApplication.status, TeacherApplicationStatus.pending);
  });

  testWidgets('teachers see no application, no notice and no result switch', (tester) async {
    final api = await signedInApi({});
    final c = await bootApp(tester, api, location: '/me/profile');
    expect(find.byKey(const ValueKey('profile-name')), findsOneWidget);
    expect(find.byKey(const ValueKey('teacher-application')), findsNothing);
    c.read(routerProvider).go('/me/notifications');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notify-teacher_application')), findsNothing);
    // The section's own request starts in the last frame.
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('students can turn off the result notification', (tester) async {
    final patched = <Map<String, dynamic>>[];
    final me = _student(_state('pending', _app()));
    final api = await signedInApi({
      'PATCH /me': (o) async {
        patched.add(bodyOf(o));
        return json({
          ...me,
          'notify_prefs': {'announcement': true, 'activity_open': true, 'teacher_application': false},
        });
      },
    }, me: me);
    final c = await bootApp(tester, api, location: '/me/notifications');
    expect(find.text('教師申請結果'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('notify-teacher_application')));
    await tester.pumpAndSettle();
    expect(patched, [
      {
        'notify_prefs': {'teacher_application': false},
      },
    ]);
    expect((c.read(authStateProvider) as SignedIn).notifyPrefs.teacherApplication, isFalse);
  });

  group('approval', () {
    PushMessage resultPush(String status) => PushMessage(
      data: {'v': '1', 'type': 'teacher_application', 'application_id': 'a1', 'status': status, 'route': '/me'},
      title: 'UniCou',
      body: '你的教師申請已通過，現在可以建立課程',
    );

    testWidgets('a result push re-reads the account: approved, the course list offers "create" at once', (tester) async {
      final push = FakePushMessaging();
      var me = _student(_state('pending', _app()));
      final api = await signedInApi({
        ...courseRoutes(list: [courseSummary('c1', '微積分', role: 'student')]),
        'PUT /me/push-tokens/fcm-token-aaaaaaaaaaaaaaaaaaaa': (o) async => json({'ok': true}),
      }, me: me);
      api.routes['GET /me'] = (o) async => json(me);
      final c = await bootApp(tester, api, location: '/courses', extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(find.byKey(const ValueKey('course-add')), findsNothing);
      expect(find.byKey(const ValueKey('create-course')), findsNothing);

      final coursesBefore = api.calls('GET', '/courses').length;
      me = {...meJson(role: 'teacher', name: '林同學'), 'teacher_application': _state('approved', _app(status: 'approved'))};
      push.foreground.add(resultPush('approved'));
      await tester.pumpAndSettle();
      final now = c.read(authStateProvider) as SignedIn;
      expect(now.role, GlobalRole.teacher);
      expect(now.canCreateCourses, isTrue);
      expect(find.byKey(const ValueKey('course-add')), findsOneWidget);
      // The course list is read again for the new role.
      expect(api.calls('GET', '/courses').length, greaterThan(coursesBefore));
    });

    testWidgets('tapping the result push opens /me and shows the outcome', (tester) async {
      final push = FakePushMessaging();
      var me = _student(_state('pending', _app()));
      final api = await signedInApi({
        ...courseRoutes(),
        'PUT /me/push-tokens/fcm-token-aaaaaaaaaaaaaaaaaaaa': (o) async => json({'ok': true}),
      }, me: me);
      api.routes['GET /me'] = (o) async => json(me);
      final c = await bootApp(tester, api, extra: [pushMessagingProvider.overrideWithValue(push)]);
      expect(currentPath(c), '/home');
      expect(find.byKey(const ValueKey('teacher-notice-pending')), findsOneWidget);

      me = _student(_state('rejected', _app(status: 'rejected', reason: '資料不足')));
      push.opened.add(resultPush('rejected'));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me');
      expect(find.byKey(const ValueKey('teacher-notice-rejected')), findsOneWidget);
    });

    testWidgets('coming back to the app re-reads a waiting application', (tester) async {
      var me = _student(_state('pending', _app()));
      final api = await signedInApi(courseRoutes(), me: me);
      api.routes['GET /me'] = (o) async => json(me);
      final c = await bootApp(tester, api);
      final before = api.calls('GET', '/me').length;
      me = {...meJson(role: 'teacher', name: '林同學'), 'teacher_application': _state('approved', _app(status: 'approved'))};
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(api.calls('GET', '/me').length, before + 1);
      expect((c.read(authStateProvider) as SignedIn).role, GlobalRole.teacher);
      expect(find.byKey(const ValueKey('teacher-notice-pending')), findsNothing);
    });

    testWidgets('opening a role notice from the notification list re-reads the account', (tester) async {
      var me = meJson(role: 'teacher', name: '林同學');
      final api = await signedInApi({
        ..._schools(),
        'GET /notifications': (o) async => json({
          'items': [
            {
              'id': 'n1',
              'kind': 'self_teacher_expired',
              'title': '帳號已改回學生身分',
              'link': '/me/profile',
              'created_at': DateTime(2026, 12, 1).millisecondsSinceEpoch,
              'read_at': DateTime(2026, 12, 1).millisecondsSinceEpoch,
            },
          ],
          'next_cursor': null,
        }),
      }, me: me);
      api.routes['GET /me'] = (o) async => json(me);
      final c = await bootApp(tester, api, location: '/notifications');
      me = _student();
      await tester.tap(find.byKey(const ValueKey('notification-n1')));
      await tester.pumpAndSettle();
      expect((c.read(authStateProvider) as SignedIn).role, GlobalRole.student);
    });

    test('pushRoute accepts the account page', () {
      PushMessage m(String r) => PushMessage(data: {'v': '1', 'type': 'teacher_application', 'route': r});
      expect(pushRoute(m('/me')), '/me');
      expect(pushRoute(m('/me/profile')), '/me/profile');
      expect(pushRoute(m('/meow')), '/update', reason: 'a page this version does not know');
      expect(pushRoute(m('/me/../admin')), isNull);
      expect(pushRoute(m('//evil.example/me')), isNull);
      expect(pushAllowedByPrefs(const NotifyPrefs(teacherApplication: false), 'teacher_application'), isFalse);
    });
  });

  testWidgets('wide windows: the row sits in the account pane beside the menu', (tester) async {
    final api = await signedInApi(_schools(), me: _student());
    await bootApp(tester, api, location: '/me/profile', size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('account-menu')), findsOneWidget);
    await _scrollTo(tester, find.byKey(const ValueKey('teacher-apply')));
    expect(find.byKey(const ValueKey('teacher-apply')), findsOneWidget);
  });
}
