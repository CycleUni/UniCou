import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

Finder key(String k) => find.byKey(ValueKey(k));

Map<String, Object?> connectionJson(String id, {String name = 'Claude', int? lastUsed = 1767312000000}) => {
  'id': id,
  'name': name,
  'connected_at': 1767225600000,
  'last_used_at': lastUsed,
  'permissions': [
    {
      'scope': 'student:read',
      'label': {'zh-TW': '課程、作業與公告', 'en': 'Courses, assignments and announcements'},
    },
  ],
};

Future<FakeApi> api(Routes routes) => signedInApi({...routes});

void main() {
  testWidgets('each connection with its dates and permissions; disconnecting asks first', (tester) async {
    var list = [connectionJson('g1'), connectionJson('g2', name: '<b>很長的名稱</b>' * 6, lastUsed: null)];
    final fake = await api({
      'GET /me/mcp-connections': (o) async => json({'results': list}),
      'DELETE /me/mcp-connections/g1': (o) async {
        list = [list.last];
        return const FakeResponse(204);
      },
    });
    await bootApp(tester, fake, location: '/me/security', size: const Size(320, 900));
    expect(key('mcp-connections'), findsOneWidget);
    expect(find.text('Claude'), findsOneWidget);
    expect(find.textContaining('最後使用'), findsOneWidget);
    expect(find.text('課程、作業與公告'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(key('mcp-disconnect-g1'));
    await tester.tap(key('mcp-disconnect-g1'));
    await tester.pumpAndSettle();
    expect(fake.calls('DELETE', '/me/mcp-connections/g1'), isEmpty);
    await tester.tap(key('confirm-ok'));
    await tester.pumpAndSettle();
    expect(fake.calls('DELETE', '/me/mcp-connections/g1'), hasLength(1));
    expect(key('mcp-g1'), findsNothing);
    expect(key('mcp-g2'), findsOneWidget);
  });

  testWidgets('without a connection there is no section', (tester) async {
    final fake = await api({
      'GET /me/mcp-connections': (o) async => json({'results': <Object>[]}),
    });
    await bootApp(tester, fake, location: '/me/security');
    expect(key('logout-all'), findsOneWidget);
    expect(key('mcp-connections'), findsNothing);
  });
}
