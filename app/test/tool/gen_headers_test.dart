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
    expect(c, contains("connect-src 'self' blob:"));
  });

  test('GOOGLE_CLIENT_ID allows Google Identity Services', () {
    final c = csp(const {'GOOGLE_CLIENT_ID': 'x.apps.googleusercontent.com'});
    expect(c, contains('https://accounts.google.com/gsi/client'));
    expect(c, contains('frame-src https://accounts.google.com/gsi/'));
    expect(c, isNot(contains('googletagmanager')));
  });

  test('APPLE_SERVICES_ID allows Sign in with Apple JS', () {
    final c = csp(const {'APPLE_SERVICES_ID': 'com.cycleuni.unicou.web'});
    expect(c, contains('https://appleid.cdn-apple.com'));
    expect(c, contains('frame-src https://appleid.apple.com'));
  });

  test('ACCOUNT_CENTER_URL lets the browser ask CycleUni who is signed in (FedCM)', () {
    expect(csp(const {'ACCOUNT_CENTER_URL': 'https://cycleuni.com/account/'}), contains("connect-src 'self' blob: https://cycleuni.com "));
    expect(csp(const {}), isNot(contains('cycleuni')));
  });

  test('ACCOUNT_CENTER_URL allows the accounts\' pictures, read with a request or shown by an <img>', () {
    const hosts = 'https://*.googleusercontent.com https://assets.unibooks.app';
    final directives = cspFor(const {'ACCOUNT_CENTER_URL': 'https://cycleuni.com/account/'});
    expect(directives.where((d) => d.contains(hosts)).map((d) => d.split(' ').first), ['img-src', 'connect-src']);
    expect(csp(const {}), isNot(contains('unibooks')));
  });

  test('the help centre (ABOUT_BASE) may be framed: the App shows its pages in an iframe', () {
    expect(csp(const {'ABOUT_BASE': 'https://help.example/about'}), contains(' https://help.example;'));
    expect(csp(const {}), contains('frame-src http://localhost:5173;'));
    expect(csp(const {'ENV': 'production'}), contains("frame-src 'none';"));
    expect(csp(const {'ABOUT_BASE': 'not a url'}), contains("frame-src 'none';"));
  });

  test('FCM_WEB_VAPID_KEY allows only Firebase\'s two token endpoints; the SDK itself is self-hosted', () {
    final c = csp(const {'FCM_WEB_VAPID_KEY': 'BKey'});
    expect(c, contains("connect-src 'self' blob: https://fcmregistrations.googleapis.com https://firebaseinstallations.googleapis.com"));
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

  test('CF_WEB_ANALYTICS allows only the script Cloudflare adds to the pages', () {
    const beacon = 'https://static.cloudflareinsights.com/beacon.min.js/';
    expect(csp(const {'CF_WEB_ANALYTICS': '1'}), matches(RegExp('script-src [^;]*${RegExp.escape(beacon)}[ ;]')));
    expect(RegExp('cloudflareinsights').allMatches(csp(const {'CF_WEB_ANALYTICS': '1'})), hasLength(1));
    expect(csp(const {'CF_WEB_ANALYTICS': ''}), isNot(contains('cloudflareinsights')));
    expect(demoHeadersFor(const ['https://unicou.app']), isNot(contains('cloudflareinsights')));
  });

  test('entry points revalidate and the unhashed asset trees cache for a week, never immutable', () {
    final h = headersFor(const {});
    for (final p in [
      '/',
      '/index.html',
      '/sw.js',
      '/flutter.js',
      '/flutter_bootstrap.js',
      '/main.dart.js',
      '/main.dart.wasm',
      '/main.dart.mjs',
      '/version.json',
      '/assets/AssetManifest.json',
      '/assets/AssetManifest.bin',
      '/assets/AssetManifest.bin.json',
      '/assets/FontManifest.json',
      '/assets/DeferredFontManifest.json',
    ]) {
      expect(h, contains('$p\n  Cache-Control: no-cache'), reason: p);
    }
    for (final p in ['/canvaskit/*', '/assets/*', '/icons/*', '/pdfjs/*', '/zxing/*']) {
      expect(h, contains('$p\n  Cache-Control: public, max-age=604800, stale-while-revalidate=86400'), reason: p);
    }
    expect(h, contains('/roster/*\n  Cache-Control: no-cache'));
    // File names carry no content hash, so immutable (or a year-long max-age) would pin stale content.
    expect(h, isNot(contains('immutable')));
  });

  test('the Apple app-links file is sent as JSON', () {
    expect(headersFor(const {}), contains('/.well-known/apple-app-site-association\n  Content-Type: application/json'));
  });

  test('the demo loads its own folder only, is not indexed, and keeps nothing for a year', () {
    final h = demoHeadersFor(['https://unicou.app']);
    final policy = h.split('\n').singleWhere((l) => l.startsWith('  Content-Security-Policy:'));
    final sources = RegExp(r'https?://[^\s;]+|wss?:[^\s;]*').allMatches(policy).map((m) => m[0]).toSet();
    expect(sources, {'https://unicou.app/demo/'});
    for (final d in policy.split(':').skip(1).join(':').split(';')) {
      if (d.contains("'self'")) expect(d.trim(), anyOf(startsWith('base-uri'), startsWith('frame-ancestors')));
    }
    expect(h, contains('X-Robots-Tag: noindex'));
    expect(h, contains('/demo/main.dart.wasm\n  Cache-Control: no-cache'));
    expect(h, contains('/demo/seb/*\n  Content-Type: application/seb\n  Cache-Control: no-cache'));
    expect(h, isNot(contains('immutable')));
  });
}
