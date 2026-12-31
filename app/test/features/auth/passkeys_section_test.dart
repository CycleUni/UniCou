import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/auth/account_pages.dart';
import 'package:unicou_app/shared/auth/passkeys.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/fake_passkeys.dart';

const uniauth = AppConfig(accountCenterUrl: 'https://cycleuni.com/account/');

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

  group('adding one here', () {
    Future<(FakeApi, List<String>)> open(WidgetTester tester, FakePasskeys device, {AppConfig config = uniauth}) async {
      var list = <Map<String, Object?>>[];
      final opened = <String>[];
      final api = await signedInApi({
        'GET /me/passkeys': (o) async => json({'results': list}),
        'POST /me/passkeys/register/options': (o) async => json({
          'challenge_id': 'c1',
          'options': {'challenge': 'abc'},
        }),
        'POST /me/passkeys/register/verify': (o) async {
          list = [key('k9', 'This phone')];
          return json({'id': 'k9', 'name': 'This phone'}, 201);
        },
      });
      await bootApp(
        tester,
        api,
        location: '/me/security',
        config: config,
        extra: [
          passkeyDeviceProvider.overrideWithValue(device),
          openAccountPageProvider.overrideWithValue((url) async {
            opened.add(url);
            return true;
          }),
        ],
      );
      return (api, opened);
    }

    Future<void> add(WidgetTester tester) async {
      await tester.ensureVisible(find.byKey(const ValueKey('passkey-add')));
      await tester.tap(find.byKey(const ValueKey('passkey-add')));
      await tester.pumpAndSettle();
    }

    testWidgets('the device makes it, the server keeps it, and the list shows it', (tester) async {
      final device = FakePasskeys();
      final (api, opened) = await open(tester, device);
      expect(device.shared, isTrue);
      await add(tester);
      expect(device.asked.single.$1, 'create');
      expect(device.asked.single.$2, {'challenge': 'abc'});
      expect(bodyOf(api.calls('POST', '/me/passkeys/register/verify').single), {
        'challenge_id': 'c1',
        'response': {'id': 'cred'},
      });
      expect(find.text('This phone'), findsOneWidget);
      expect(opened, isEmpty);
    });

    testWidgets('closing the sheet changes nothing', (tester) async {
      final (api, _) = await open(tester, FakePasskeys(answer: null));
      await add(tester);
      expect(api.calls('POST', '/me/passkeys/register/verify'), isEmpty);
      expect(
        find.descendant(of: find.byKey(const ValueKey('passkeys')), matching: find.byKey(const ValueKey('error-banner'))),
        findsNothing,
      );
    });

    testWidgets('where it cannot be done it is said, and the account center is the way', (tester) async {
      final (_, opened) = await open(tester, FakePasskeys(error: PasskeyDevice.unavailable));
      await add(tester);
      expect(find.text('這裡無法使用通行密鑰，請改用其他方式，例如帳號中心。'), findsOneWidget);
      expect(opened, isEmpty);
      await add(tester);
      expect(opened, [uniauth.accountCenterUrl]);
    });

    testWidgets('one already here is said, and adding stays here', (tester) async {
      final (_, opened) = await open(tester, FakePasskeys(error: PasskeyDevice.exists));
      await add(tester);
      expect(find.text('這個裝置已經有這個帳號的通行密鑰。'), findsOneWidget);
      await add(tester);
      expect(opened, isEmpty);
    });

    testWidgets('local accounts: the same list and adding, on a device that can; nothing where it cannot', (tester) async {
      final device = FakePasskeys();
      await open(tester, device, config: testConfig);
      expect(device.shared, isFalse);
      await add(tester);
      expect(find.text('This phone'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await open(tester, FakePasskeys(here: false), config: testConfig);
      expect(find.byKey(const ValueKey('passkeys')), findsNothing);
    });
  });
}
