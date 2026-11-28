// Writes the App Worker's `_headers` (SDD §7.1): CSP and document security headers per environment.
//
//   dart run tool/gen_headers.dart --env staging --out build/site/_headers
import 'dart:convert';
import 'dart:io';

String csp({required String apiOrigin, required String wsOrigin}) => [
  "default-src 'self'",
  "script-src 'self' 'wasm-unsafe-eval' https://challenges.cloudflare.com",
  'frame-src https://challenges.cloudflare.com',
  ["img-src 'self' blob: data:", if (apiOrigin.isNotEmpty) apiOrigin].join(' '),
  ["connect-src 'self'", if (apiOrigin.isNotEmpty) apiOrigin, wsOrigin].join(' '),
  "style-src 'self' 'unsafe-inline'",
  "font-src 'self'",
  "object-src 'none'",
  "base-uri 'self'", // route mode relies on <base href="/app/">; 'none' would break it
  "frame-ancestors 'none'",
].join('; ');

void main(List<String> args) {
  String arg(String name) {
    final i = args.indexOf('--$name');
    if (i < 0 || i + 1 >= args.length) {
      stderr.writeln('usage: dart run tool/gen_headers.dart --env <env> --out <path>');
      exit(64);
    }
    return args[i + 1];
  }

  final env = jsonDecode(File('env/${arg('env')}.json').readAsStringSync()) as Map<String, dynamic>;
  final apiBase = (env['API_BASE'] as String? ?? '').replaceAll(RegExp(r'/+$'), '');
  // W phase: the API is another origin. D phase: same origin, but the socket still needs wss://<host>.
  final httpOrigin = apiBase.isNotEmpty ? apiBase : (env['PUBLIC_ORIGIN'] as String? ?? '');
  if (httpOrigin.isEmpty) {
    stderr.writeln('env needs API_BASE or PUBLIC_ORIGIN');
    exit(1);
  }
  final u = Uri.parse(httpOrigin);
  // Uri.origin only accepts http(s), so build the ws origin by hand.
  final ws = '${u.scheme == 'https' ? 'wss' : 'ws'}://${u.host}${u.hasPort ? ':${u.port}' : ''}';
  final headers = [
    '/*',
    '  Content-Security-Policy: ${csp(apiOrigin: apiBase, wsOrigin: ws)}',
    '  X-Frame-Options: DENY',
    '  X-Content-Type-Options: nosniff',
    '  Referrer-Policy: strict-origin-when-cross-origin',
    '  Permissions-Policy: geolocation=(self), camera=(self)',
    '',
  ].join('\n');
  File(arg('out')).writeAsStringSync(headers);
  stdout.writeln('wrote ${arg('out')}');
}
