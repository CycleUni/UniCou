import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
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

String _challengeFor(String verifier) => base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');

Future<void> goToAccountCenter(String center, {String? method}) async {
  if (Env.demo) return; // the demo leaves its own folder for nothing
  final verifier = _random(32);
  final state = _random(32);
  web.window.sessionStorage.setItem(_key, jsonEncode({'verifier': verifier, 'state': state}));
  final base = center.endsWith('/') ? center : '$center/';
  final url = Uri.parse('${base}authorize').replace(
    queryParameters: {
      'client_id': 'unicou',
      'redirect_uri': _redirectUri,
      'state': state,
      'code_challenge': _challengeFor(verifier),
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

/// FedCM with `params` (the PKCE challenge travels in them): Chrome and Edge 132 and later. Older ones would drop the
/// challenge and show the browser's own error, so they get no chooser; Safari and Firefox have no FedCM.
bool get _fedcmSupported {
  if (!globalContext.has('IdentityCredential')) return false;
  final data = (web.window.navigator as JSObject)['userAgentData'];
  final brands = data == null ? null : (data as JSObject)['brands'].dartify();
  if (brands is! List) return false;
  return brands.any((b) => b is Map && b['brand'] == 'Chromium' && (int.tryParse('${b['version']}') ?? 0) >= 132);
}

/// The token CycleUni answers with is an authorization code, redeemed exactly like the one of [goToAccountCenter].
AccountCenterPrompt? promptAccountCenter(String center) {
  if (!_fedcmSupported) return null;
  final base = Uri.parse(center.endsWith('/') ? center : '$center/');
  final verifier = _random(32);
  final abort = web.AbortController();
  final options =
      {
            'identity': {
              'context': 'signin',
              'providers': [
                {
                  'configURL': base.resolve('api/fedcm/config.json').toString(),
                  'clientId': 'unicou',
                  'params': {'redirect_uri': _redirectUri, 'code_challenge': _challengeFor(verifier)},
                },
              ],
            },
            // Never by itself: someone who just signed out must not be signed in again without a click.
            'mediation': 'required',
          }.jsify()!
          as JSObject;
  options['signal'] = abort.signal;
  Future<AccountCenterReturn?> ask() async {
    try {
      final credentials = (web.window.navigator as JSObject)['credentials']! as JSObject;
      final credential = await credentials.callMethod<JSPromise<JSObject?>>('get'.toJS, options).toDart;
      final code = credential?['token'];
      if (code == null || !code.isA<JSString>()) return null;
      return AccountCenterReturn(code: (code as JSString).toDart, verifier: verifier, redirectUri: _redirectUri);
    } on Object {
      return null; // nobody signed in, closed, cancelled, blocked, or refused: the buttons are still there
    }
  }

  return AccountCenterPrompt(result: ask(), cancel: () => abort.abort());
}
