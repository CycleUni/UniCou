import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../../core/auth/session.dart';
import '../../core/config/env.dart';
import '../../core/errors/app_error.dart';
import '../../core/network/api_base.dart';

/// The app's redirect scheme; the API sends `com.cycleuni.unicou:/sso?code=…` (or `?sso_error=…`) back.
const _callbackScheme = 'com.cycleuni.unicou';

/// iOS / Android: the school's sign-in in the system's auth browser (ASWebAuthenticationSession / Custom Tabs), never
/// a web view. The API hands back a one-time code bound to this run's PKCE challenge; the verifier redeems it for
/// the session (`POST /auth/sso/exchange`). Closing the browser is not an error. Throws AppErrors.
Future<void> signInWithSchool(WidgetRef ref, String schoolId, {String? returnTo}) async {
  final session = ref.read(sessionProvider);
  final verifier = _verifier();
  final challenge = base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
  final start = Uri.parse('${apiBaseUrl(Env.apiBase, Uri.base)}/auth/sso/${Uri.encodeComponent(schoolId)}/start')
      .replace(queryParameters: {'client': 'native', 'code_challenge': challenge});
  final String result;
  try {
    result = await FlutterWebAuth2.authenticate(url: start.toString(), callbackUrlScheme: _callbackScheme);
  } on PlatformException catch (e) {
    if (e.code == 'CANCELED') return;
    throw const AppError(code: 'auth.errSchoolSsoFailed');
  }
  final back = Uri.parse(result).queryParameters;
  final error = back['sso_error'];
  if (error != null) throw AppError(code: error);
  final code = back['code'];
  if (code == null) throw const AppError(code: 'auth.errSchoolSsoFailed');
  await session.schoolSignIn(code: code, verifier: verifier);
}

/// RFC 7636 code verifier: 64 characters from the unreserved set.
String _verifier() {
  const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
  final rnd = Random.secure();
  return String.fromCharCodes(Iterable.generate(64, (_) => chars.codeUnitAt(rnd.nextInt(chars.length))));
}
