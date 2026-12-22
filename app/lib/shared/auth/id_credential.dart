import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// A Google / Apple ID token, the raw nonce it is bound to, and (Apple, first authorisation only) the user's name, whole and in its two parts.
/// The API checks the token's `nonce` claim against the SHA-256 of [nonce] (api/src/services/accounts/nonce.ts).
class IdCredential {
  const IdCredential(this.token, {this.nonce, this.name, this.givenName, this.familyName});

  final String token;
  final String? nonce;
  final String? name;
  final String? givenName;
  final String? familyName;

  /// The fields `POST /auth/google|apple`, `/auth/reauth` and `/me/identities/*` take.
  Map<String, Object> toBody({bool withName = true}) => {
    'credential': token,
    'nonce': ?nonce,
    if (withName) ...{'name': ?name, 'given_name': ?givenName, 'family_name': ?familyName},
  };
}

/// An OpenID Connect nonce: [raw] goes to our API, [hashed] (SHA-256, hex) to the provider, which signs it into the
/// ID token. A token lifted from elsewhere is useless without [raw], which never leaves this app and our API.
class OidcNonce {
  OidcNonce._(this.raw);

  /// 32 random bytes as base64url without padding (43 characters).
  factory OidcNonce.generate([Random? random]) {
    final r = random ?? Random.secure();
    final bytes = List<int>.generate(32, (_) => r.nextInt(256));
    return OidcNonce._(base64UrlEncode(bytes).replaceAll('=', ''));
  }

  @visibleForTesting
  factory OidcNonce.fromRaw(String raw) = OidcNonce._;

  final String raw;

  String get hashed => sha256.convert(utf8.encode(raw)).toString();
}
