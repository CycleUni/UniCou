import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/auth/account_pages.dart';

import '../../helpers/fake_api.dart';

const uniauth = AppConfig(turnstileSiteKey: 'test-key', webAuthMode: 'cookie', accountCenterUrl: 'https://cycleuni.com/account/');

Map<String, Object?> key(String id, String name, {int? lastUsed}) => {
  'id': id,
  'name': name,
  'created_at': DateTime(2026, 3, 4).millisecondsSinceEpoch,
  'last_used_at': lastUsed,
};

void main() {
  testWidgets('UniAuth accounts: the passkeys are listed with their dates; adding goes to the account center', (tester) async {
    final opened = <String>[];
    final api = await signedInApi({
      'GET /me/passkeys': (o) async => json({
        'results': [key('k1', 'MacBook', lastUsed: DateTime(2026, 5, 6).millisecondsSinceEpoch), key('k2', 'iPhone')],
      }),
    });
    await bootApp(
      tester,
      api,
      location: '/me/security',
      config: uniauth,
      extra: [
        openAccountPageProvider.overrideWithValue((url) async {
          opened.add(url);
          return true;
        }),
      ],
    );
    expect(find.byKey(const ValueKey('passkeys')), findsOneWidget);
    expect(find.text('MacBook'), findsOneWidget);
    expect(find.text('iPhone'), findsOneWidget);
    expect(find.textContaining('從未使用'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('passkey-add')));
    await tester.tap(find.byKey(const ValueKey('passkey-add')));
    await tester.pumpAndSettle();
    expect(opened, [uniauth.accountCenterUrl]);
  });

  testWidgets('renaming sends the new name; removing asks first and then deletes', (tester) async {
    final sent = <String>[];
    var list = [key('k1', 'MacBook')];
    final api = await signedInApi({
      'GET /me/passkeys': (o) async => json({'results': list}),
      'PATCH /me/passkeys/k1': (o) async {
        sent.add('rename ${bodyOf(o)['name']}');
        list = [key('k1', bodyOf(o)['name'] as String)];
        return json({'id': 'k1', 'name': bodyOf(o)['name']});
      },
      'DELETE /me/passkeys/k1': (o) async {
        sent.add('delete');
        list = [];
        return json({}, 204);
      },
    });
    await bootApp(tester, api, location: '/me/security', config: uniauth);
    await tester.ensureVisible(find.byKey(const ValueKey('passkey-rename-k1')));
    await tester.tap(find.byKey(const ValueKey('passkey-rename-k1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('passkey-rename-field')), '工作用');
    await tester.tap(find.byKey(const ValueKey('passkey-rename-save')));
    await tester.pumpAndSettle();
    expect(sent, ['rename 工作用']);
    expect(find.text('工作用'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('passkey-remove-k1')));
    await tester.pumpAndSettle();
    expect(sent, ['rename 工作用']);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(sent, ['rename 工作用', 'delete']);
    expect(find.byKey(const ValueKey('passkeys-empty')), findsOneWidget);
  });
}
