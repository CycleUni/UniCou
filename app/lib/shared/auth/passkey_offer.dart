import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/capabilities.dart';

/// The system's side of signing in with a CycleUni passkey (`PasskeySignIn` in the runners).
///  - iOS 16+: the passkey is suggested above the keyboard while a user name field has the focus.
///  - Android 9+: the system's sheet, and only when this device has a passkey to offer.
/// Everything that is not a chosen passkey (none there, closed, an older system) is null, never an error.
class PasskeySystem {
  const PasskeySystem();

  static const channelName = 'com.cycleuni.unicou/passkeys';
  static const _channel = MethodChannel(channelName);

  /// [options]: WebAuthn's PublicKeyCredentialRequestOptionsJSON. Answers with its AuthenticationResponseJSON.
  Future<Map<String, dynamic>?> get(Map<String, dynamic> options) async {
    try {
      final answer = await _channel.invokeMethod<String>('get', jsonEncode(options));
      return answer == null ? null : jsonDecode(answer) as Map<String, dynamic>;
    } on Object {
      return null;
    }
  }

  /// Withdraw what [get] is offering; it then answers null.
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on Object {
      // No runner side (tests, an old build): nothing was offered.
    }
  }
}

final passkeySystemProvider = Provider<PasskeySystem>((ref) => const PasskeySystem());

/// `POST /auth/passkey/options`: what the passkey signs, and the id the answer goes back with.
typedef PasskeyChallenge = ({String id, Map<String, dynamic> options});

/// Offers the person's passkeys on the sign-in page without a button of their own. The page starts it when it opens
/// and [stop]s it before any other sign-in. It is an extra: whatever goes wrong before a passkey is chosen is silent.
class PasskeyOffer {
  PasskeyOffer({required this.system, required this.platform, required this.challenge, required this.picked});

  /// The API's challenge lasts 10 minutes, and the suggestion may wait longer than that for a tap.
  static const renewAfter = Duration(minutes: 9);

  final PasskeySystem system;
  final PlatformCapabilities platform;
  final Future<PasskeyChallenge> Function() challenge;
  final void Function(String challengeId, Map<String, dynamic> response) picked;

  /// The run in progress; a new object for each, so an old run notices that it was replaced.
  Object? _run;

  /// Offered once per page on Android: its sheet covers the page, and closing it is an answer.
  bool _shown = false;

  /// Start offering, unless that is already going on.
  void start() {
    if (_run != null || !platform.isMobileApp || (platform.isAndroid && _shown)) return;
    _shown = true;
    unawaited(_offer(_run = Object()));
  }

  void stop() {
    if (_run == null) return;
    _run = null;
    unawaited(system.cancel());
  }

  Future<void> _offer(Object run) async {
    try {
      while (_run == run) {
        final asked = await challenge();
        if (_run != run) return;
        var renew = false;
        // The Android sheet is not kept waiting, and showing it again would be a second question.
        final timer = platform.isAndroid
            ? null
            : Timer(renewAfter, () {
                renew = true;
                unawaited(system.cancel());
              });
        final Map<String, dynamic>? response;
        try {
          response = await system.get(asked.options);
        } finally {
          timer?.cancel();
        }
        if (_run != run) return;
        if (response != null) {
          _run = null;
          picked(asked.id, response);
          return;
        }
        if (!renew) break;
      }
    } on Object {
      // Offline, or an API without passkeys.
    }
    if (_run == run) _run = null;
  }
}
