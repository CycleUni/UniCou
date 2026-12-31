// The apps' side of adding and using a passkey: the runners' channel, and what their errors become.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/core/platform/capabilities.dart';
import 'package:unicou_app/shared/auth/passkey_offer.dart';
import 'package:unicou_app/shared/auth/passkeys.dart';
import 'package:unicou_app/shared/auth/passkeys_native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(PasskeySystem.channelName);
  const phone = NativePasskeyDevice(PlatformCapabilities(isWeb: false));
  const mac = NativePasskeyDevice(PlatformCapabilities(isWeb: false, platform: TargetPlatform.macOS));
  final calls = <MethodCall>[];

  void answer(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call);
      return handler(call);
    });
  }

  tearDown(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('only CycleUni passkeys, only on a phone whose system can', () async {
    answer((_) async => true);
    expect(await phone.available(shared: true), isTrue);
    expect(await phone.available(shared: false), isFalse);
    expect(await mac.available(shared: true), isFalse);
    answer((_) async => false);
    expect(await phone.available(shared: true), isFalse);
  });

  test('the options go as JSON and the answer comes back', () async {
    answer((_) async => '{"id":"cred"}');
    expect(await phone.create({'challenge': 'a'}), {'id': 'cred'});
    expect(await phone.get({'challenge': 'b'}), {'id': 'cred'});
    expect([for (final c in calls) (c.method, c.arguments)], [('create', '{"challenge":"a"}'), ('use', '{"challenge":"b"}')]);
  });

  test('closing is nothing; the rest is said', () async {
    Future<void> fails(String code, Matcher matcher) async {
      answer((_) async => throw PlatformException(code: code));
      await expectLater(phone.create({}), matcher);
    }

    await fails('cancelled', completion(isNull));
    await fails('exists', throwsA(isA<AppError>().having((e) => e.code, 'code', PasskeyDevice.exists)));
    await fails('unavailable', throwsA(isA<AppError>().having((e) => e.code, 'code', PasskeyDevice.unavailable)));
  });
}
