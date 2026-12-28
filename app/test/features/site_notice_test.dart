import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/features/notice/site_notice.dart';

import '../helpers/fake_api.dart';

const banner = ValueKey('site-notice');

Map<String, Object?> statusJson(String id) => {
  'status': 'ok',
  'notice': {'id': id, 'level': 'warning', 'message_zh': '週六凌晨維護', 'message_en': 'Maintenance on Saturday', 'ends_at': null},
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('site notice: shows on any page, closes, and stays closed on this device', (tester) async {
    final api = await signedInApi({'GET /status': (o) async => json(statusJson('n1'))});
    await bootApp(tester, api, location: '/me');
    expect(find.byKey(banner), findsOneWidget);
    expect(find.text('週六凌晨維護'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('site-notice-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(banner), findsNothing);
    expect(find.byKey(const ValueKey('account-menu')), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString(siteNoticeDismissedKey.physical), 'n1');
  });

  testWidgets('site notice: one closed earlier is not shown again, a newly published one is', (tester) async {
    SharedPreferences.setMockInitialValues({'uc.v1.g.notice_dismissed': 'n1'});
    var id = 'n1';
    final c = await bootApp(tester, await signedInApi({'GET /status': (o) async => json(statusJson(id))}), location: '/me');
    expect(find.byKey(banner), findsNothing);
    id = 'n2';
    c.invalidate(siteStatusProvider);
    await tester.pumpAndSettle();
    expect(find.byKey(banner), findsOneWidget);
  });

  testWidgets('site notice: nothing shows when the server cannot be asked', (tester) async {
    await bootApp(tester, await signedInApi({}), location: '/me');
    expect(find.byKey(banner), findsNothing);
    expect(find.byKey(const ValueKey('account-menu')), findsOneWidget);
  });
}
