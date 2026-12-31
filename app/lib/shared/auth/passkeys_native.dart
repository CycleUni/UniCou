import 'dart:convert';

import 'package:flutter/services.dart';

import '../../core/platform/capabilities.dart';
import 'passkey_offer.dart';
import 'passkeys.dart';

PasskeyDevice passkeyDevice(PlatformCapabilities platform) => NativePasskeyDevice(platform);

/// iOS 16+ and Android 9+, over the runners' own channel. CycleUni's passkeys only: the app cannot make passkeys for a
/// UniCou of its own (local accounts), and the desktop apps have no system sheet here.
class NativePasskeyDevice extends PasskeyDevice {
  const NativePasskeyDevice(this.platform);
  final PlatformCapabilities platform;

  static const _channel = MethodChannel(PasskeySystem.channelName);

  @override
  Future<bool> available({required bool shared}) async {
    if (!shared || !platform.isMobileApp) return false;
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on Object {
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>?> create(Map<String, dynamic> options) => _ask('create', options);

  @override
  Future<Map<String, dynamic>?> get(Map<String, dynamic> options) => _ask('use', options);

  Future<Map<String, dynamic>?> _ask(String method, Map<String, dynamic> options) async {
    try {
      final answer = await _channel.invokeMethod<String>(method, jsonEncode(options));
      return answer == null ? null : jsonDecode(answer) as Map<String, dynamic>;
    } on PlatformException catch (e) {
      return passkeyFailure(e.code);
    } on MissingPluginException {
      return passkeyFailure('unavailable');
    }
  }
}
