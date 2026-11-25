import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';

import '../../helpers/fake_api.dart';

Map<String, dynamic> user(String id, {String role = 'student', String teacher = 'none', bool banned = false, int updatedAt = 100}) => {
  'id': id,
  'email': '$id@example.edu',
  'display_name': '使用者$id',
  'role': role,
  'teacher_status': teacher,
  'is_active': true,
  'is_banned': banned,
  'activated': true,
  'created_at': 1,
  'updated_at': updatedAt,
};

/// Small user table on the fake backend.
class Users {
  final rows = {'p1': user('p1', teacher: 'pending'), 's1': user('s1')};
  final queries = <Map<String, dynamic>>[];
  final patches = <Map<String, dynamic>>[];

  Routes routes() => {
    'GET /courses': (o) async => json({'results': <Object>[]}),
    'GET /admin/users': (o) async {
      queries.add(o.queryParameters);
      final pending = o.queryParameters['teacher_status'] == 'pending';
      final q = '${o.queryParameters['q'] ?? ''}';
      final list = rows.values.where((u) => (!pending || u['teacher_status'] == 'pending') && '${u['email']}'.contains(q)).toList();
      return json({'results': list, 'next_cursor': null});
    },
    for (final id in ['p1', 's1'])
      'PATCH /admin/users/$id': (o) async {
        final b = bodyOf(o);
        patches.add(b);
        final u = rows[id]!;
        if (b['expected_updated_at'] != u['updated_at']) return FakeResponse.error(409, 'common.errConflict');
        if (b['teacher_status'] == 'approved') u['role'] = 'teacher';
        u.addAll({
          if (b['teacher_status'] != null) 'teacher_status': b['teacher_status'],
          if (b['is_banned'] != null) 'is_banned': b['is_banned'],
          'updated_at': (u['updated_at'] as int) + 1,
        });
        return json(u);
      },
  };
}

Future<FakeApi> adminApi(Users users) => signedInApi(
  users.routes(),
  me: meJson(id: 'admin', role: 'admin'),
);

void main() {
  testWidgets('non-admins are sent away from /admin (to the home page)', (tester) async {
    final api = await signedInApi({
      'GET /courses': (o) async => json({'results': <Object>[]}),
    }, me: meJson(role: 'teacher'));
    final c = await bootApp(tester, api, location: '/admin/users');
    expect(currentPath(c), '/home');
  });

  testWidgets('opens on pending teacher applications; approving removes the row', (tester) async {
    final users = Users();
    await bootApp(tester, await adminApi(users), location: '/admin/users', size: const Size(1280, 800));
    expect(users.queries.first['teacher_status'], 'pending');
    expect(find.text('使用者p1'), findsOneWidget);
    expect(find.text('使用者s1'), findsNothing);
    expect(find.byType(DesktopSidebar), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('approve-p1')));
    await tester.pumpAndSettle();
    expect(users.patches.single, {'expected_updated_at': 100, 'teacher_status': 'approved'});
    expect(users.rows['p1']!['role'], 'teacher');
    expect(find.byKey(const ValueKey('admin-empty')), findsOneWidget);
  });

  testWidgets('ban asks first and updates the row in place', (tester) async {
    final users = Users();
    await bootApp(tester, await adminApi(users), location: '/admin/users');
    await tester.tap(find.text('全部使用者'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ban-s1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(users.patches.single, {'expected_updated_at': 100, 'is_banned': true});
    expect(find.text('已停權'), findsOneWidget);
    expect(find.byKey(const ValueKey('unban-s1')), findsOneWidget);
  });

  testWidgets('no actions are offered on your own row', (tester) async {
    final users = Users()..rows['admin'] = user('admin', role: 'admin');
    await bootApp(tester, await adminApi(users), location: '/admin/users');
    await tester.tap(find.text('全部使用者'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ban-admin')), findsNothing);
    expect(find.byKey(const ValueKey('ban-s1')), findsOneWidget);
  });

  testWidgets('search sends q to the server', (tester) async {
    final users = Users();
    await bootApp(tester, await adminApi(users), location: '/admin/users');
    await tester.tap(find.text('全部使用者'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('admin-search')), 's1@');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(users.queries.last['q'], 's1@');
    expect(find.textContaining('使用者p1'), findsNothing);
    expect(find.textContaining('使用者s1'), findsOneWidget);
  });

  testWidgets('stale sign-in explains itself and offers to sign in again', (tester) async {
    final users = Users();
    final api = await adminApi(users);
    api.routes['PATCH /admin/users/p1'] = (o) async => FakeResponse.error(403, 'auth.errRecentSignInRequired');
    await bootApp(tester, api, location: '/admin/users');
    await tester.tap(find.byKey(const ValueKey('approve-p1')));
    await tester.pumpAndSettle();
    expect(find.text('為了安全，請重新登入後再操作'), findsOneWidget);
    expect(find.text('重新登入'), findsOneWidget);
  });

  testWidgets('a conflicting edit reloads the list', (tester) async {
    final users = Users();
    await bootApp(tester, await adminApi(users), location: '/admin/users');
    users.rows['p1']!['updated_at'] = 999; // someone else edited
    final before = users.queries.length;
    await tester.tap(find.byKey(const ValueKey('approve-p1')));
    await tester.pumpAndSettle();
    expect(find.text('資料已被其他人修改，請重新載入'), findsOneWidget);
    expect(users.queries.length, greaterThan(before));
  });
}
