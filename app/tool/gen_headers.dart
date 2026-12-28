// Writes the Web build's `_headers` (SDD §7.1): CSP, document security headers and the static-asset cache policy.
// The App, the Admin console and the API are one Worker on one origin, so every source is 'self'
// ('self' also covers the same-host ws:/wss: live socket, CSP Level 3). Third parties are allowed only for what the
// build turns on (read from build/dart-defines.json, written by tool/defines.dart):
//   GOOGLE_CLIENT_ID    Google Identity Services (sign-in button)
//   APPLE_SERVICES_ID   Sign in with Apple JS (its popup is a window, not a frame; the script may frame appleid.apple.com)
//   ACCOUNT_CENTER_URL  CycleUni's sign-in in the browser's account chooser (FedCM; the browser holds it to connect-src), and
//                       the accounts' pictures: from Google, or from UniBooks for accounts brought over from there
//   GA_MEASUREMENT_ID   Google Analytics 4 (gtag.js)
//   CLARITY_PROJECT_ID  Microsoft Clarity
//   CF_WEB_ANALYTICS    Cloudflare Web Analytics: the edge adds the script; it reports to /cdn-cgi/rum on this origin
//   FCM_WEB_VAPID_KEY   Web push: Firebase's token endpoints (the SDK itself is self-hosted)
// and the help centre (ABOUT_BASE; a local build falls back to Env's default), whose pages the App shows in an iframe.
//
//   dart run tool/gen_headers.dart --out build/site/_headers [--defines build/dart-defines.json]
//   dart run tool/gen_headers.dart --demo --out <path> --origin https://unicou.app    # the /demo/* block
import 'dart:convert';
import 'dart:io';

import 'package:unicou_app/core/config/env.dart';

/// The CSP directives for a build with these dart-defines.
List<String> cspFor(Map<String, Object?> defines) {
  bool on(String k) => (defines[k] as String? ?? '').isNotEmpty;
  final google = on('GOOGLE_CLIENT_ID');
  final apple = on('APPLE_SERVICES_ID');
  final ga = on('GA_MEASUREMENT_ID');
  final clarity = on('CLARITY_PROJECT_ID');
  final cloudflare = defines['CF_WEB_ANALYTICS'] == '1';
  final fcmWeb = on('FCM_WEB_VAPID_KEY');
  final center = defines['ACCOUNT_CENTER_URL'] as String? ?? '';
  final about = defines['ABOUT_BASE'] as String? ?? (defines['ENV'] == 'production' ? '' : Env.aboutBase);
  final aboutUri = about.isEmpty ? null : Uri.tryParse(about);
  final aboutOrigin = aboutUri != null && aboutUri.hasScheme && aboutUri.host.isNotEmpty ? aboutUri.origin : null;
  // Flutter reads a picture with a request (connect-src) and falls back to an <img> (img-src).
  const pictures = 'https://*.googleusercontent.com https://assets.unibooks.app';
  String join(List<String> parts) => parts.join(' ');
  return [
    "default-src 'self'",
    join([
      "script-src 'self' 'wasm-unsafe-eval'",
      if (google) 'https://accounts.google.com/gsi/client',
      if (apple) 'https://appleid.cdn-apple.com',
      if (ga) 'https://www.googletagmanager.com',
      if (clarity) 'https://www.clarity.ms https://*.clarity.ms',
      if (cloudflare) 'https://static.cloudflareinsights.com/beacon.min.js/',
    ]),
    join([
      'frame-src',
      if (!google && !apple && aboutOrigin == null) "'none'",
      if (google) 'https://accounts.google.com/gsi/',
      if (apple) 'https://appleid.apple.com',
      ?aboutOrigin,
    ]),
    join([
      "img-src 'self' blob: data:",
      if (center.isNotEmpty) pictures,
      if (ga) 'https://*.google-analytics.com https://*.googletagmanager.com',
      if (clarity) 'https://*.clarity.ms https://c.bing.com',
    ]),
    join([
      // blob: the photo picker on the web hands over the picked photo as a blob: URL, which is then read with a
      // fetch; without it "choose from photos" fails before the upload starts.
      "connect-src 'self' blob:",
      // Web push: the self-hosted Firebase SDK (web/firebase/) talks to these two to get an FCM token.
      if (fcmWeb) 'https://fcmregistrations.googleapis.com https://firebaseinstallations.googleapis.com',
      if (google) 'https://accounts.google.com/gsi/',
      if (center.isNotEmpty) ...[Uri.parse(center).origin, pictures],
      if (ga) 'https://*.google-analytics.com https://*.analytics.google.com https://*.googletagmanager.com',
      if (clarity) 'https://*.clarity.ms https://c.bing.com',
    ]),
    join(["style-src 'self' 'unsafe-inline'", if (google) 'https://accounts.google.com/gsi/style']),
    "font-src 'self'",
    "object-src 'none'",
    "base-uri 'self'", // <base href> must keep working; 'none' would break it
    "frame-ancestors 'none'",
  ];
}

String headersFor(Map<String, Object?> defines) => [
  '/*',
  '  Content-Security-Policy: ${cspFor(defines).join('; ')}',
  '  X-Frame-Options: DENY',
  // UniBooks' static headers: HSTS and COOP on the pages too, not only on /api (same-origin-allow-popups keeps
  // Google Identity Services' popup working).
  '  Strict-Transport-Security: max-age=31536000; includeSubDomains',
  '  Cross-Origin-Opener-Policy: same-origin-allow-popups',
  '  X-Content-Type-Options: nosniff',
  // strict-origin-when-cross-origin also lets Google Identity Services see the page's origin.
  '  Referrer-Policy: strict-origin-when-cross-origin',
  '  Permissions-Policy: geolocation=(self), camera=(self)',
  '',
  // Which app opens this site's links (site/well-known/). Apple fixes the name, which has no extension, so the type
  // has to be said.
  '/.well-known/apple-app-site-association',
  '  Content-Type: application/json',
  '',
  // Cache policy. The entry points keep their names across releases, so they must revalidate on every load:
  // a stale index.html / flutter_bootstrap.js / sw.js / version.json would pin a client to the old build
  // (no-cache still allows a stored copy, it only forces revalidation, so unchanged files answer 304).
  // '/' is the same document as /index.html (html_handling auto-trailing-slash, SPA fallback), so it needs
  // the rule too: _headers matches the request path, not the file served for it.
  '/',
  '  Cache-Control: no-cache',
  '/index.html',
  '  Cache-Control: no-cache',
  '/sw.js',
  '  Cache-Control: no-cache',
  '/flutter.js',
  '  Cache-Control: no-cache',
  '/flutter_bootstrap.js',
  '  Cache-Control: no-cache',
  '/main.dart.js',
  '  Cache-Control: no-cache',
  '/main.dart.wasm',
  '  Cache-Control: no-cache',
  '/main.dart.mjs',
  '  Cache-Control: no-cache',
  '/version.json',
  '  Cache-Control: no-cache',
  '',
  // The large, rarely-changing trees. Their file names carry no content hash (canvaskit.wasm,
  // Icon-512.png, pdf.min.mjs all keep their name when their content changes), so no
  // immutable and no year-long max-age: a Flutter upgrade serving a year-cached canvaskit against a new
  // main.dart.js breaks the App. Seven days plus a day of
  // stale-while-revalidate bounds that staleness while still skipping the multi-MB re-download on most
  // visits. Manifest files under /assets/ change with every build, so later rules force them to no-cache.
  // /pdfjs/ is copied in by scripts/build-site.sh (pdfjs-dist, pinned by api/package.json), not by
  // the Flutter build; the rule lives here so the whole cache policy is in one place.
  '/canvaskit/*',
  '  Cache-Control: public, max-age=604800, stale-while-revalidate=86400',
  '/assets/*',
  '  Cache-Control: public, max-age=604800, stale-while-revalidate=86400',
  '/assets/AssetManifest.json',
  '  Cache-Control: no-cache',
  '/assets/AssetManifest.bin',
  '  Cache-Control: no-cache',
  '/assets/AssetManifest.bin.json',
  '  Cache-Control: no-cache',
  '/assets/FontManifest.json',
  '  Cache-Control: no-cache',
  '/assets/DeferredFontManifest.json',
  '  Cache-Control: no-cache',
  '/icons/*',
  '  Cache-Control: public, max-age=604800, stale-while-revalidate=86400',
  '/pdfjs/*',
  '  Cache-Control: public, max-age=604800, stale-while-revalidate=86400',
  // Copied in the same way (zxing-wasm, the QR decoder of the check-in camera).
  '/zxing/*',
  '  Cache-Control: public, max-age=604800, stale-while-revalidate=86400',
  // Built from api/src/services/roster/convert: it must match the API that reads its rows (SDD §22.87).
  '/roster/*',
  '  Cache-Control: no-cache',
  '',
].join('\n');

/// The rules of the help centre's demo (SDD §22.79), appended to the App's by scripts/build-site.sh. Everything the page
/// loads must be one of its own files: the policy names `<origin>/demo/`, not 'self', so not even this site's API is
/// reachable. The help centre (same origin) may frame it, and no search engine lists it. HSTS, COOP, nosniff,
/// Referrer-Policy and Permissions-Policy stay as the App's.
String demoHeadersFor(List<String> origins) {
  final own = [for (final o in origins) '$o/demo/'].join(' ');
  final csp = [
    'default-src $own',
    "script-src $own 'wasm-unsafe-eval'",
    'connect-src $own blob: data:',
    'img-src $own blob: data:',
    "style-src $own 'unsafe-inline'",
    'font-src $own',
    "frame-src 'none'",
    "object-src 'none'",
    "form-action 'none'",
    "base-uri 'self'",
    "frame-ancestors 'self'",
  ].join('; ');
  const entry = ['', 'index.html', 'flutter_bootstrap.js', 'main.dart.js', 'main.dart.wasm', 'main.dart.mjs', 'splash.js', 'version.json'];
  const manifests = ['AssetManifest.json', 'AssetManifest.bin', 'AssetManifest.bin.json', 'FontManifest.json'];
  return [
    '/demo/*',
    '  ! Content-Security-Policy',
    '  ! X-Frame-Options',
    '  Content-Security-Policy: $csp',
    '  X-Robots-Tag: noindex, nofollow',
    // As the App's: names without a hash revalidate, the big trees are kept for a week.
    for (final f in entry) ...['/demo/$f', '  Cache-Control: no-cache'],
    for (final d in ['canvaskit', 'assets', 'icons']) ...[
      '/demo/$d/*',
      '  Cache-Control: public, max-age=604800, stale-while-revalidate=86400',
    ],
    for (final f in manifests) ...['/demo/assets/$f', '  ! Cache-Control', '  Cache-Control: no-cache'],
    // SEB's settings files (tool/gen_demo_seb.dart): they keep their names across releases.
    '/demo/seb/*',
    '  Content-Type: application/seb',
    '  Cache-Control: no-cache',
    '',
  ].join('\n');
}

void main(List<String> args) {
  final i = args.indexOf('--out');
  if (i < 0 || i + 1 >= args.length) {
    stderr.writeln('usage: dart run tool/gen_headers.dart --out <path> [--defines build/dart-defines.json]');
    exit(64);
  }
  if (args.contains('--demo')) {
    final origins = [
      for (var k = 0; k + 1 < args.length; k++)
        if (args[k] == '--origin') Uri.parse(args[k + 1]).origin,
    ];
    if (origins.isEmpty) {
      stderr.writeln('--demo needs --origin <https://site>');
      exit(64);
    }
    File(args[i + 1]).writeAsStringSync(demoHeadersFor(origins));
    stdout.writeln('wrote ${args[i + 1]}');
    return;
  }
  final d = args.indexOf('--defines');
  var defines = const <String, Object?>{};
  if (d >= 0 && d + 1 < args.length) {
    defines = Map<String, Object?>.from(jsonDecode(File(args[d + 1]).readAsStringSync()) as Map);
  }
  File(args[i + 1]).writeAsStringSync(headersFor(defines));
  stdout.writeln('wrote ${args[i + 1]}');
}
