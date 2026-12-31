import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/app_error.dart';
import '../../core/platform/capabilities.dart';
import 'passkeys_native.dart' if (dart.library.js_interop) 'passkeys_web.dart' as impl;

/// Making and using a passkey on purpose: adding one from the account page, and "confirm your identity". (Offering one on
/// the sign-in page is [PasskeySystem], which stays silent; here a failure is said in words.) The web asks the browser,
/// iOS / Android the system (`PasskeySignIn` in the runners). Options and answers are WebAuthn's own JSON.
abstract class PasskeyDevice {
  const PasskeyDevice();

  /// Whether this device can at all. [shared]: the passkeys are CycleUni's (cycleuni.com), so a browser must be able to
  /// use them from this site (Related Origin Requests), and an app must be one that the domain lists.
  Future<bool> available({required bool shared});

  /// Null when the person gave it up. Throws an AppError ([unavailable], [exists]).
  Future<Map<String, dynamic>?> create(Map<String, dynamic> options);

  /// Null when the person gave it up. Throws an AppError ([unavailable]).
  Future<Map<String, dynamic>?> get(Map<String, dynamic> options);

  static const unavailable = 'client.errPasskeyUnavailable';
  static const exists = 'client.errPasskeyExists';
}

/// What a platform's error means: the person's own choice (null), or something to tell them.
Null passkeyFailure(String reason) => switch (reason) {
  'cancelled' => null,
  'exists' => throw const AppError(code: PasskeyDevice.exists),
  _ => throw const AppError(code: PasskeyDevice.unavailable),
};

final passkeyDeviceProvider = Provider<PasskeyDevice>((ref) => impl.passkeyDevice(ref.watch(platformCapabilitiesProvider)));
