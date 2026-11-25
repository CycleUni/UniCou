import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';

import '../../helpers/fake_api.dart';

Map<String, dynamic> _staff() => {...meJson(id: 'staff', role: 'admin', name: '校務人員'), 'admin_scope': 'school'};

void main() {
  testWidgets('school staff: only the users page in the admin frame; audit and platform periods redirect to users', (tester) async {
    final api = await signedInApi({
      'GET /admin/users': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    }, me: _staff());
    final c = await bootApp(tester, api, location: '/admin/audit', size: const Size(1280, 1600));
    expect(currentPath(c), '/admin/users');
    expect(find.text('節次表'), findsNothing);
    expect(find.text('稽核紀錄'), findsNothing);

    c.read(routerProvider).go('/admin/periods');
    await tester.pumpAndSettle();
    expect(currentPath(c), '/admin/users');
  });

  testWidgets('platform admins keep all three destinations', (tester) async {
    final api = await signedInApi({
      'GET /admin/users': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    }, me: meJson(id: 'admin', role: 'admin'));
    await bootApp(tester, api, location: '/admin/users', size: const Size(1280, 1600));
    expect(find.text('節次表'), findsOneWidget);
    expect(find.text('稽核紀錄'), findsOneWidget);
  });
}
