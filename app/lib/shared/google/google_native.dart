import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/env.dart';
import '../auth/id_credential.dart';

/// Google's own button is the web's; here a button of ours starts [platformGoogleCredential].
Widget platformGoogleButton(String clientId, {required ValueChanged<IdCredential> onCredential, required ValueChanged<Object> onError}) =>
    const SizedBox.shrink();

Future<void>? _initialized;

/// google_sign_in takes the nonce once, at initialize, so it is one per app run; its raw value stays in memory.
final _nonce = OidcNonce.generate();

/// google_sign_in 7: `serverClientId` is the *web* client id, so the ID token's audience is the one the API checks
/// (GOOGLE_CLIENT_ID); iOS also needs its own client id. Android needs an Android OAuth client for the app's
/// package name and signing certificate in the same Google Cloud project.
Future<void> _init(String webClientId) => _initialized ??= GoogleSignIn.instance.initialize(
  clientId: defaultTargetPlatform == TargetPlatform.iOS ? Env.googleIosClientId : null,
  serverClientId: webClientId,
  nonce: _nonce.hashed,
);

/// Opens Google's account chooser and returns the ID token, or null when the user closes it.
Future<IdCredential?> platformGoogleCredential(String clientId) async {
  await _init(clientId);
  try {
    final account = await GoogleSignIn.instance.authenticate();
    final token = account.authentication.idToken;
    if (token == null || token.isEmpty) throw StateError('Google returned no ID token');
    return IdCredential(token, nonce: _nonce.raw);
  } on GoogleSignInException catch (e) {
    // Closing the account chooser is not an error.
    if (e.code == GoogleSignInExceptionCode.canceled || e.code == GoogleSignInExceptionCode.interrupted) return null;
    rethrow;
  }
}
