import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  testWidgets('audit log lists events with request ids; navigation switches pages', (tester) async {
    final api = await signedInApi({
      'GET /courses': (o) async => json({'results': <Object>[]}),
      'GET /admin/users': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      'GET /admin/audit': (o) async => json({
        'results': [
          {
            'id': 'a1',
            'actor_id': 'admin',
            'course_id': null,
            'action': 'admin.user_update',
            'target_type': 'user',
            'target_id': 'p1',
            'details': null,
            'request_id': 'rq-1',
            'created_at': DateTime(2026, 11, 20, 9, 30).millisecondsSinceEpoch,
          },
        ],
        'next_cursor': null,
      }),
    }, me: meJson(id: 'admin', role: 'admin'));
    final c = await bootApp(tester, api, location: '/admin/users', size: const Size(1280, 800));
    await tester.tap(find.text('稽核紀錄'));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/admin/audit');
    expect(find.text('admin.user_update'), findsOneWidget);
    expect(find.textContaining('rq-1'), findsOneWidget);
    expect(find.text('2026-11-20 09:30:00'), findsOneWidget);
  });
}
