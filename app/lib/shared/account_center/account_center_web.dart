import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:web/web.dart' as web;

import '../../core/config/env.dart';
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
  if (Env.demo) return; // the demo leaves its own folder for nothing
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

AccountCenterReturn? _captured;

/// Called once from `main`, before the router runs: the page address at load. While the App checks who is signed in the
/// router first moves to `/splash?from=…` and only later back to `/login?code&state`, and the browser address lags a
/// frame behind that, so a login page reading the address itself could find the `code` gone and do nothing at all.
void captureAccountCenterReturn() => _captured = _read();

/// Back from CycleUni with `?code&state` that this tab asked for; null otherwise (nothing is exchanged). Handed out once.
AccountCenterReturn? takeAccountCenterReturn() {
  final r = _captured ?? _read();
  _captured = null;
  return r;
}

AccountCenterReturn? _read() {
  final params = Uri.base.queryParameters;
  final code = params['code'];
  final saved = web.window.sessionStorage.getItem(_key);
  if (code == null) {
    // Canceled or refused on CycleUni's page (?error=…): the attempt is over, so its PKCE pair goes too;
    // the login page reads the error itself and shows it.
    if (params['error'] != null) web.window.sessionStorage.removeItem(_key);
    return null;
  }
  if (saved == null) return null;
  web.window.sessionStorage.removeItem(_key);
  final m = jsonDecode(saved) as Map<String, dynamic>;
  if (params['state'] != m['state']) return null;
  return AccountCenterReturn(code: code, verifier: m['verifier'] as String, redirectUri: _redirectUri);
}
