// Writes the Web build's `_headers` (SDD §7.1): CSP and document security headers.
// The App, the Admin console and the API are one Worker on one origin, so every source is 'self'
// ('self' also covers the same-host ws:/wss: live socket, CSP Level 3). Third parties are allowed only for what the
// build turns on (read from build/dart-defines.json, written by tool/defines.dart):
//   GOOGLE_CLIENT_ID    Google Identity Services (sign-in button)
//   APPLE_SERVICES_ID   Sign in with Apple JS (its popup is a window, not a frame; the script may frame appleid.apple.com)
//   GA_MEASUREMENT_ID   Google Analytics 4 (gtag.js)
//   CLARITY_PROJECT_ID  Microsoft Clarity
// and always the help centre (ABOUT_BASE, else Env's default), whose pages the App shows in an iframe.
//
//   dart run tool/gen_headers.dart --out build/site/_headers [--defines build/dart-defines.json]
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
  String join(List<String> parts) => parts.join(' ');
  return [
    "default-src 'self'",
    join([
      "script-src 'self' 'wasm-unsafe-eval' https://challenges.cloudflare.com",
      // Always: the google_sign_in plugin's web part loads this script as soon as it is registered, whether or not
      // Google sign-in is configured; blocking it showed a CSP / cross-origin error on every page load.
      'https://accounts.google.com/gsi/client',
      if (apple) 'https://appleid.cdn-apple.com',
      if (ga) 'https://www.googletagmanager.com',
      if (clarity) 'https://www.clarity.ms https://*.clarity.ms',
    ]),
    join([
      'frame-src https://challenges.cloudflare.com',
      if (google) 'https://accounts.google.com/gsi/',
      if (apple) 'https://appleid.apple.com',
      Uri.parse(defines['ABOUT_BASE'] as String? ?? Env.aboutBase).origin,
    ]),
    join([
      "img-src 'self' blob: data:",
      if (ga) 'https://*.google-analytics.com https://*.googletagmanager.com',
      if (clarity) 'https://*.clarity.ms https://c.bing.com',
    ]),
    join([
      "connect-src 'self'",
      if (google) 'https://accounts.google.com/gsi/',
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
].join('\n');

void main(List<String> args) {
  final i = args.indexOf('--out');
  if (i < 0 || i + 1 >= args.length) {
    stderr.writeln('usage: dart run tool/gen_headers.dart --out <path> [--defines build/dart-defines.json]');
    exit(64);
  }
  final d = args.indexOf('--defines');
  var defines = const <String, Object?>{};
  if (d >= 0 && d + 1 < args.length) {
    defines = Map<String, Object?>.from(jsonDecode(File(args[d + 1]).readAsStringSync()) as Map);
  }
  File(args[i + 1]).writeAsStringSync(headersFor(defines));
  stdout.writeln('wrote ${args[i + 1]}');
}
