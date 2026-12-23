import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/push/push_messaging.dart';
import 'package:unicou_app/core/push/push_service.dart';
import 'package:unicou_app/core/routing/router.dart';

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

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('one tap on "become a teacher" sends it (no form, no school question) and the account is a teacher at once', (tester) async {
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
    // D26: one confirmation stating the consequence comes before anything is sent.
    expect(sent, isEmpty);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('teacher-apply-form')), findsNothing);
    expect(sent, [
      {'school_id': null},
    ]);
    expect(find.text('教師身分已啟用，現在可以建立課程。'), findsOneWidget);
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
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.text('你已有一筆審核中的教師申請，請等候結果或先撤回'), findsOneWidget);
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

  group('first sign-in', () {
    Future<(FakeApi, List<Map<String, dynamic>>)> newAccount({int status = 201, String role = 'student'}) async {
      final sent = <Map<String, dynamic>>[];
      final api = FakeApi({
        ...courseRoutes(),
        ..._schools(),
        'POST /auth/login': (o) async =>
            FakeResponse(status, {'access_token': 'at', 'refresh_token': 'rt', 'user': meJson(role: role, name: '林同學')}),
        'POST /me/teacher-application': (o) async {
          sent.add(bodyOf(o));
          return json(_state('pending', _app()), 201);
        },
      });
      return (api, sent);
    }

    Future<ProviderContainer> signIn(WidgetTester tester, FakeApi api) async {
      final c = await bootApp(tester, api);
      final done = c.read(sessionProvider).login(email: 'u1@example.edu', password: 'password123', turnstileToken: 't');
      await tester.pumpAndSettle();
      await done;
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets('a new student is asked once; ticking "I am a teacher" is the whole step', (tester) async {
      final (api, sent) = await newAccount();
      final c = await signIn(tester, api);
      expect(currentPath(c), '/home');
      expect(find.byKey(const ValueKey('teacher-welcome')), findsOneWidget);
      expect(find.byKey(const ValueKey('teacher-apply-form')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('teacher-welcome-check')));
      await tester.pumpAndSettle();
      expect(sent, [
        {'school_id': null},
      ]);
      expect(find.byKey(const ValueKey('teacher-welcome')), findsNothing);
      expect((c.read(authStateProvider) as SignedIn).welcome, isFalse);
    });

    testWidgets('skipping leaves a plain student who can apply later', (tester) async {
      final (api, sent) = await newAccount();
      final c = await signIn(tester, api);
      await tester.tap(find.byKey(const ValueKey('teacher-welcome-skip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('teacher-welcome')), findsNothing);
      expect(sent, isEmpty);
      expect((c.read(authStateProvider) as SignedIn).welcome, isFalse);
      // Not asked again on the way back to Home.
      c.read(routerProvider).go('/me/profile');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('teacher-apply')), findsOneWidget);
      c.read(routerProvider).go('/home');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('teacher-welcome')), findsNothing);
    });

    testWidgets('an existing account, or a new teacher (school sign-in), is not asked', (tester) async {
      final (api, _) = await newAccount(status: 200);
      await signIn(tester, api);
      expect(find.byKey(const ValueKey('teacher-welcome')), findsNothing);
    });

    testWidgets('a new account that is already a teacher is not asked', (tester) async {
      final (api, _) = await newAccount(role: 'teacher');
      await signIn(tester, api);
      expect(find.byKey(const ValueKey('teacher-welcome')), findsNothing);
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
