import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';
import 'dart:ui' show Locale;

import 'package:crypto/crypto.dart';
import 'package:web/web.dart' as web;

import '../../core/config/env.dart';
import '../../l10n/gen/app_localizations.dart';
import 'account_center.dart';

const _key = 'uc-pkce';

/// Web: a full-page trip through CycleUni's own sign-in (where the passkey lives): authorization code + PKCE, back
/// to `/login?code&state` by way of `/auth/callback`, the one address of UniCou registered there. The Worker passes the answer on to
/// the part whose name is in front of the `state` (api/src/lib/signInCallback.ts): `app.` is this one.
bool get accountCenterRedirectSupported => true;

String get _redirectUri => '${web.window.location.origin}/auth/callback';
const _statePrefix = 'app.';

String _random(int bytes) {
  final rnd = Random.secure();
  return base64Url.encode(List<int>.generate(bytes, (_) => rnd.nextInt(256))).replaceAll('=', '');
}

String _challengeFor(String verifier) => base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');

Future<void> goToAccountCenter(String center, {String? method, required AccountCenterDemand demand}) async {
  if (Env.demo) return; // the demo leaves its own folder for nothing
  final verifier = _random(32);
  final state = '$_statePrefix${_random(32)}';
  // The page the person was on their way to (`/login?from=…`): CycleUni sends the browser back without it.
  final from = Uri.base.queryParameters['from'];
  web.window.sessionStorage.setItem(_key, jsonEncode({'verifier': verifier, 'state': state, 'from': ?from}));
  web.window.location.assign(_authorizeUrl(center, verifier: verifier, state: state, method: method, demand: demand));
}

String _authorizeUrl(
  String center, {
  required String verifier,
  required String state,
  required AccountCenterDemand demand,
  String? method,
}) {
  final base = center.endsWith('/') ? center : '$center/';
  return Uri.parse('${base}authorize')
      .replace(
        queryParameters: {
          'client_id': 'unicou',
          'redirect_uri': _redirectUri,
          'state': state,
          'code_challenge': _challengeFor(verifier),
          'code_challenge_method': 'S256',
          // Which method CycleUni's login page puts first: apple | google | passkey (anything else: its normal order).
          'method': ?method,
          ...demand.query,
        },
      )
      .toString();
}

/// Marks the `state` of a sign-in that runs in a window of its own (see [relayAccountCenterReturn]).
const _windowState = '${_statePrefix}window.';

const _channel = 'unicou-account-center';

/// CycleUni's page in its own window, back to `/login` there; that page hands the code over ([relayAccountCenterReturn]).
/// Through a BroadcastChannel, which only this origin can use: Cross-Origin-Opener-Policy may cut `window.opener`.
AccountCenterWindow? openAccountCenterWindow(String center, {String? method}) {
  if (Env.demo) return null;
  final verifier = _random(32);
  final state = '$_windowState${_random(32)}';
  final channel = web.BroadcastChannel(_channel);
  final done = Completer<AccountCenterReturn?>();
  channel.onmessage = ((web.MessageEvent e) {
    final data = e.data;
    if (data == null || !data.isA<JSString>() || done.isCompleted) return;
    final m = jsonDecode((data as JSString).toDart) as Map<String, dynamic>;
    if (m['state'] != state) return; // of an earlier window
    channel.close();
    final code = m['code'] as String?;
    done.complete(code == null ? null : AccountCenterReturn(code: code, verifier: verifier, redirectUri: _redirectUri));
  }).toJS;
  final url = _authorizeUrl(center, verifier: verifier, state: state, method: method, demand: AccountCenterDemand.recent);
  final opened = web.window.open(url, 'unicou-account-center', 'popup,width=480,height=760');
  if (opened == null) {
    channel.close();
    return null;
  }
  return AccountCenterWindow(result: done.future, cancel: () => channel.close());
}

/// Called first in `main`. In the window of [openAccountCenterWindow], back from CycleUni: hand the answer to the page that
/// opened it and close. True means that the App must not start here (it would be a second one on the same session).
bool relayAccountCenterReturn() {
  final params = Uri.base.queryParameters;
  final state = params['state'];
  if (state == null || !state.startsWith(_windowState)) return false;
  web.BroadcastChannel(_channel).postMessage(jsonEncode({'state': state, 'code': params['code']}).toJS);
  // The code leaves the address, and a browser that does not let a page close its window shows what to do.
  web.window.history.replaceState(null, '', Uri.base.path);
  final language = web.document.documentElement?.getAttribute('lang') ?? '';
  final l10n = lookupAppLocalizations(Locale(language.startsWith('en') ? 'en' : 'zh'));
  Timer(const Duration(milliseconds: 100), () => web.window.close());
  Timer(const Duration(milliseconds: 600), () => web.document.body?.textContent = l10n.accountWindowDone);
  return true;
}

AccountCenterReturn? _captured;

/// Called once from `main`, before the router runs: the page address at load. While the App checks who is signed in the
/// router first moves to `/splash?from=…` and only later back to `/login?code&state`, and the browser address lags a
/// frame behind that, so a login page reading the address itself could find the `code` gone and do nothing at all.
void captureAccountCenterReturn() {
  _restoreTarget();
  _captured = _read();
}

/// Puts `from` back into the address, for the router to go on to once signed in ([withReturnTarget]).
void _restoreTarget() {
  final saved = web.window.sessionStorage.getItem(_key);
  if (saved == null) return;
  final to = withReturnTarget(Uri.base, jsonDecode(saved) as Map<String, dynamic>);
  if (to != null) web.window.history.replaceState(null, '', to.toString());
}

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
  final state = m['state'] as String;
  if (params['state'] != state) return null;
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
