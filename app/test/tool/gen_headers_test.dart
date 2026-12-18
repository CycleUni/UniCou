// tool/gen_headers.dart: third-party sources only for what the build turns on.
import 'package:flutter_test/flutter_test.dart';

import '../../tool/gen_headers.dart';

void main() {
  String csp(Map<String, Object?> d) => cspFor(d).join('; ');

  test('a build without Google or analytics ids allows no Google, GA or Clarity host', () {
    final c = csp(const {'API_BASE': ''});
    expect(c, isNot(contains('google')));
    expect(c, isNot(contains('clarity')));
    expect(c, isNot(contains('apple')));
    expect(c, contains("connect-src 'self'"));
  });

  test('GOOGLE_CLIENT_ID allows Google Identity Services', () {
    final c = csp(const {'GOOGLE_CLIENT_ID': 'x.apps.googleusercontent.com'});
    expect(c, contains('https://accounts.google.com/gsi/client'));
    expect(c, contains('frame-src https://challenges.cloudflare.com https://accounts.google.com/gsi/'));
    expect(c, isNot(contains('googletagmanager')));
  });

  test('APPLE_SERVICES_ID allows Sign in with Apple JS', () {
    final c = csp(const {'APPLE_SERVICES_ID': 'com.cycleuni.unicou.web'});
    expect(c, contains('https://appleid.cdn-apple.com'));
    expect(c, contains('frame-src https://challenges.cloudflare.com https://appleid.apple.com'));
  });

  test('the help centre (ABOUT_BASE) may be framed: the App shows its pages in an iframe', () {
    expect(csp(const {'ABOUT_BASE': 'https://help.example/about'}), contains(' https://help.example;'));
    expect(csp(const {}), contains('frame-src https://challenges.cloudflare.com http://localhost:5173;'));
    expect(csp(const {'ENV': 'production'}), contains('frame-src https://challenges.cloudflare.com;'));
  });

  test('FCM_WEB_VAPID_KEY allows only Firebase\'s two token endpoints; the SDK itself is self-hosted', () {
    final c = csp(const {'FCM_WEB_VAPID_KEY': 'BKey'});
    expect(c, contains("connect-src 'self' https://fcmregistrations.googleapis.com https://firebaseinstallations.googleapis.com"));
    expect(c, isNot(contains('gstatic')));
    expect(csp(const {}), isNot(contains('fcmregistrations')));
  });

  test('GA and Clarity ids allow their tags and collectors', () {
    final c = csp(const {'GA_MEASUREMENT_ID': 'G-ABC', 'CLARITY_PROJECT_ID': 'abc12'});
    expect(c, contains('https://www.googletagmanager.com'));
    expect(c, contains('https://*.google-analytics.com'));
    expect(c, contains('https://www.clarity.ms'));
    expect(headersFor(const {}), contains('Referrer-Policy: strict-origin-when-cross-origin'));
  });

  test('only the fonts are cached long; the code and the engine are revalidated on every start', () {
    final h = headersFor(const {});
    expect(h, contains('/assets/assets/fonts/*\n  Cache-Control: public, max-age=2592000'));
    expect('Cache-Control'.allMatches(h), hasLength(1));
  });
}
