// Writes the Web build's `_headers` (SDD §7.1): CSP and document security headers.
// The App, the Admin console and the API are one Worker on one origin, so every source is 'self'
// ('self' also covers the same-host ws:/wss: live socket, CSP Level 3) and nothing depends on the environment.
//
//   dart run tool/gen_headers.dart --out build/site/_headers
import 'dart:io';

const csp = [
  "default-src 'self'",
  "script-src 'self' 'wasm-unsafe-eval' https://challenges.cloudflare.com",
  'frame-src https://challenges.cloudflare.com',
  "img-src 'self' blob: data:",
  "connect-src 'self'",
  "style-src 'self' 'unsafe-inline'",
  "font-src 'self'",
  "object-src 'none'",
  "base-uri 'self'", // <base href> must keep working; 'none' would break it
  "frame-ancestors 'none'",
];

void main(List<String> args) {
  final i = args.indexOf('--out');
  if (i < 0 || i + 1 >= args.length) {
    stderr.writeln('usage: dart run tool/gen_headers.dart --out <path>');
    exit(64);
  }
  final headers = [
    '/*',
    '  Content-Security-Policy: ${csp.join('; ')}',
    '  X-Frame-Options: DENY',
    '  X-Content-Type-Options: nosniff',
    '  Referrer-Policy: strict-origin-when-cross-origin',
    '  Permissions-Policy: geolocation=(self), camera=(self)',
    '',
  ].join('\n');
  File(args[i + 1]).writeAsStringSync(headers);
  stdout.writeln('wrote ${args[i + 1]}');
}
