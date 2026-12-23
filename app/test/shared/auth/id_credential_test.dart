import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/shared/auth/id_credential.dart';

void main() {
  test('OidcNonce.hashed is the hex SHA-256 of the raw value, as the API recomputes it', () {
    // The FIPS 180-2 vector for "abc", reached through a nonce whose raw value is "abc".
    expect(OidcNonce.fromRaw('abc').hashed, 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  });

  test('OidcNonce: 43 base64url characters, a fresh one each time, hashed with SHA-256 (hex)', () {
    final a = OidcNonce.generate();
    final b = OidcNonce.generate();
    expect(a.raw, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    expect(a.raw, isNot(b.raw));
    expect(a.hashed, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(OidcNonce.generate(Random(1)).raw, OidcNonce.generate(Random(1)).raw);
  });

  test('IdCredential.toBody: the name only when asked, nothing null', () {
    const c = IdCredential('tok', nonce: 'n', name: '王小明', givenName: '小明', familyName: '王');
    expect(c.toBody(), {'credential': 'tok', 'nonce': 'n', 'name': '王小明', 'given_name': '小明', 'family_name': '王'});
    expect(c.toBody(withName: false), {'credential': 'tok', 'nonce': 'n'});
    expect(const IdCredential('tok').toBody(), {'credential': 'tok'});
  });

  test('AppConfig reads apple_enabled and apple_services_id from /config', () {
    final on = AppConfig.fromJson({'apple_enabled': true, 'apple_services_id': 'com.cycleuni.unicou.web'});
    expect(on.appleEnabled, isTrue);
    expect(on.appleServicesId, 'com.cycleuni.unicou.web');
    final off = AppConfig.fromJson(const {});
    expect(off.appleEnabled, isFalse);
    expect(off.appleServicesId, '');
  });
}
