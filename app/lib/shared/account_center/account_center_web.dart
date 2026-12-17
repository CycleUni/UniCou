import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:web/web.dart' as web;

import 'account_center.dart';

const _key = 'uc-pkce';

/// Web: a full-page trip through CycleUni's own sign-in (where the passkey lives): authorization code + PKCE, back
/// to `/login?code&state`. `https://<this origin>/login` is a registered redirect URI there.
bool get accountCenterRedirectSupported => true;

String get _redirectUri => '${web.window.location.origin}/login';

String _random(int bytes) {
  final rnd = Random.secure();
  return base64Url.encode(List<int>.generate(bytes, (_) => rnd.nextInt(256))).replaceAll('=', '');
}

Future<void> goToAccountCenter(String center, {String? method}) async {
  final verifier = _random(32);
  final state = _random(32);
  final challenge = base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
  web.window.sessionStorage.setItem(_key, jsonEncode({'verifier': verifier, 'state': state}));
  final base = center.endsWith('/') ? center : '$center/';
  final url = Uri.parse('${base}authorize').replace(
    queryParameters: {
      'client_id': 'unicou',
      'redirect_uri': _redirectUri,
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      // Which method CycleUni's login page puts first: apple | google | passkey (anything else: its normal order).
      'method': ?method,
    },
  );
  web.window.location.assign(url.toString());
}

/// Back from CycleUni with `?code&state` that this tab asked for; null otherwise (nothing is exchanged).
AccountCenterReturn? takeAccountCenterReturn() {
  final params = Uri.base.queryParameters;
  final code = params['code'];
  final saved = web.window.sessionStorage.getItem(_key);
  if (code == null || saved == null) return null;
  web.window.sessionStorage.removeItem(_key);
  final m = jsonDecode(saved) as Map<String, dynamic>;
  if (params['state'] != m['state']) return null;
  return AccountCenterReturn(code: code, verifier: m['verifier'] as String, redirectUri: _redirectUri);
}
