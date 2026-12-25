import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/session.dart';
import '../../core/config/env.dart';
import '../../core/errors/app_error.dart';
import '../../core/network/api_base.dart';
import 'browser_trip.dart';

/// The apps: the school's sign-in in the system's auth browser ([browserTrip]), never a web view. The API hands back a
/// one-time code bound to this run's PKCE challenge; the verifier redeems it for the session (`POST /auth/sso/exchange`).
/// Closing the browser is not an error. Throws AppErrors.
Future<void> signInWithSchool(WidgetRef ref, String schoolId, {String? returnTo}) =>
    _signIn(ref.read(sessionProvider), Uri.encodeComponent(schoolId), {'client': 'native'});

/// The apps with shared accounts: the same trip to CycleUni's own sign-in page, where every method works; [method]
/// (`apple` / `google`) goes first there. False when the person closed or cancelled it.
Future<bool> signInAtAccountCenter(SessionService session, {String? method}) => _signIn(session, 'account', {'method': ?method});

/// "Confirm your identity" with the same trip: the sign-in made there proves the account of the session in use. What comes back
/// is CycleUni's own code, made for the API's callback address, and `POST /auth/reauth` redeems it.
Future<bool> reauthAtAccountCenter(SessionService session, {String? method}) => _trip(
  'account',
  {'method': ?method, 'reauth': '1'},
  ({required code, required verifier}) => session.reauthenticateAtAccountCenter(
    code: code,
    verifier: verifier,
    redirectUri: '${apiBaseUrl(Env.apiBase, Uri.base)}/auth/sso/callback',
  ),
);

Future<bool> _signIn(SessionService session, String page, Map<String, String> query) => _trip(page, query, session.schoolSignIn);

Future<bool> _trip(
  String page,
  Map<String, String> query,
  Future<void> Function({required String code, required String verifier}) redeem,
) async {
  final verifier = _verifier();
  final challenge = base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
  final start = Uri.parse('${apiBaseUrl(Env.apiBase, Uri.base)}/auth/sso/$page/start');
  final back = await browserTrip(
    (port) => start.replace(queryParameters: {...query, 'code_challenge': challenge, if (port != null) 'port': '$port'}),
  );
  if (back == null) return false;
  final error = back['sso_error'];
  // An unknown code is shown as it is, and anything on this computer can send one: only what looks like a code of ours.
  if (error != null) throw AppError(code: RegExp(r'^[A-Za-z]+\.err[A-Za-z]+$').hasMatch(error) ? error : 'auth.errSchoolSsoFailed');
  final code = back['code'];
  if (code == null) throw const AppError(code: 'auth.errSchoolSsoFailed');
  await redeem(code: code, verifier: verifier);
  return true;
}

/// RFC 7636 code verifier: 64 characters from the unreserved set.
String _verifier() {
  const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
  final rnd = Random.secure();
  return String.fromCharCodes(Iterable.generate(64, (_) => chars.codeUnitAt(rnd.nextInt(chars.length))));
}
