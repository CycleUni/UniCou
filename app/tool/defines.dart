// Writes build/dart-defines.json for `--dart-define-from-file`, from the server's configuration — the same idea
// as UniBooks' client/scripts/set-env.js. Settings shared with the Worker have ONE source: the production
// `vars` in api/wrangler.jsonc. Local builds (without --production) overlay api/.dev.vars, the file
// `wrangler dev` reads (or .dev.vars.example before the first `npm run dev`). Only public values are read.
//
//   dart run tool/defines.dart                 # local: flutter run / native build against wrangler dev
//   dart run tool/defines.dart --production    # release native build (needs SITE_ORIGIN, ABOUT_BASE, PRIVACY_URL, TERMS_URL)
//   dart run tool/defines.dart --web [--production]   # Web build: always same origin (API_BASE "")
//
// Web builds are served by the Worker itself, on every host it answers (workers.dev, the Custom Domain), so
// they must not pin an API URL. Native apps have no page origin, so they call SITE_ORIGIN.
import 'dart:convert';
import 'dart:io';

/// Parses JSONC: drops // and /* */ comments outside strings, and trailing commas.
Map<String, dynamic> parseJsonc(String text) {
  final out = StringBuffer();
  var inStr = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    final next = i + 1 < text.length ? text[i + 1] : '';
    if (inStr) {
      out.write(ch);
      if (ch == r'\' && i + 1 < text.length) {
        out.write(text[++i]);
      } else if (ch == '"') {
        inStr = false;
      }
    } else if (ch == '"') {
      inStr = true;
      out.write(ch);
    } else if (ch == '/' && next == '/') {
      while (i < text.length && text[i] != '\n') {
        i++;
      }
      out.write('\n');
    } else if (ch == '/' && next == '*') {
      i += 2;
      while (i + 1 < text.length && !(text[i] == '*' && text[i + 1] == '/')) {
        i++;
      }
      i++;
    } else {
      out.write(ch);
    }
  }
  final json = out.toString().replaceAllMapped(RegExp(r',(\s*[}\]])'), (m) => m[1]!);
  return jsonDecode(json) as Map<String, dynamic>;
}

/// KEY=value lines; later lines win, as in wrangler.
Map<String, String> parseDevVars(String text) {
  final vars = <String, String>{};
  for (final line in const LineSplitter().convert(text)) {
    final m = RegExp(r'^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$').firstMatch(line);
    if (m == null) continue;
    vars[m[1]!] = m[2]!.replaceAllMapped(RegExp(r'''^(['"])(.*)\1$'''), (q) => q[2]!);
  }
  return vars;
}

Map<String, String> defines({
  required Map<String, dynamic> wranglerVars,
  Map<String, String> devVars = const {},
  required bool production,
  required bool web,
}) {
  final vars = <String, String>{for (final e in wranglerVars.entries) e.key: '${e.value}', if (!production) ...devVars};
  final origin = (vars['SITE_ORIGIN'] ?? '').replaceAll(RegExp(r'/+$'), '');
  // A store build must not ship with legal links that go nowhere. Web builds are not stopped here: CI builds the Web
  // App without these, and a real deploy is stopped by `npm run deploy:check` (api/scripts/deploy-config.mjs).
  final missing = [
    if (!web)
      for (final k in [
        'SITE_ORIGIN',
        if (production) ...const ['ABOUT_BASE', 'PRIVACY_URL', 'TERMS_URL'],
      ])
        if ((vars[k] ?? '').trim().isEmpty) k,
  ];
  if (missing.isNotEmpty) {
    throw StateError(
      '${missing.join(', ')} empty: set in the "vars" of api/wrangler.jsonc (production) or api/.dev.vars (local) for native builds',
    );
  }
  final about = (vars['ABOUT_BASE'] ?? '').trim().replaceAll(RegExp(r'/+$'), '');
  return {
    'ENV': production ? 'production' : 'local',
    // Left out when empty: an empty define would override Env's local default with ''.
    if (about.isNotEmpty) 'ABOUT_BASE': about,
    // Web only, for the CSP (tool/gen_headers.dart); the App itself reads it from GET /config.
    if (web && (vars['ACCOUNT_CENTER_URL'] ?? '').isNotEmpty) 'ACCOUNT_CENTER_URL': vars['ACCOUNT_CENTER_URL']!,
    'API_BASE': web ? '' : origin,
    'TURNSTILE_SITE_KEY': vars['TURNSTILE_SITE_KEY'] ?? '',
    'GOOGLE_CLIENT_ID': vars['GOOGLE_CLIENT_ID'] ?? '',
    'GOOGLE_IOS_CLIENT_ID': vars['GOOGLE_IOS_CLIENT_ID'] ?? '',
    'APPLE_SERVICES_ID': vars['APPLE_SERVICES_ID'] ?? '',
    // The iOS app's update button (SDD §22.79).
    'APP_STORE_URL': vars['APP_STORE_URL'] ?? '',
    'GA_MEASUREMENT_ID': vars['GA_MEASUREMENT_ID'] ?? '',
    'CLARITY_PROJECT_ID': vars['CLARITY_PROJECT_ID'] ?? '',
    'CF_WEB_ANALYTICS': vars['CF_WEB_ANALYTICS'] ?? '',
    // Web push (FCM web): public Firebase Web app config; the VAPID key empty = no push on the Web App. Web builds only.
    'FCM_PROJECT_ID': web ? (vars['FCM_PROJECT_ID'] ?? '') : '',
    'FCM_WEB_API_KEY': web ? (vars['FCM_WEB_API_KEY'] ?? '') : '',
    'FCM_WEB_APP_ID': web ? (vars['FCM_WEB_APP_ID'] ?? '') : '',
    'FCM_WEB_SENDER_ID': web ? (vars['FCM_WEB_SENDER_ID'] ?? '') : '',
    'FCM_WEB_VAPID_KEY': web ? (vars['FCM_WEB_VAPID_KEY'] ?? '') : '',
  };
}

void main(List<String> args) {
  final production = args.contains('--production');
  final web = args.contains('--web');
  final api = Directory('../api');
  final wrangler = parseJsonc(File('${api.path}/wrangler.jsonc').readAsStringSync());
  var devVars = const <String, String>{};
  if (!production) {
    final local = File('${api.path}/.dev.vars');
    final example = File('${api.path}/.dev.vars.example');
    final file = local.existsSync() ? local : example;
    if (file.existsSync()) devVars = parseDevVars(file.readAsStringSync());
  }
  final Map<String, String> out;
  try {
    out = defines(wranglerVars: (wrangler['vars'] as Map<String, dynamic>?) ?? {}, devVars: devVars, production: production, web: web);
  } on StateError catch (e) {
    stderr.writeln(e.message);
    exit(1);
  }
  Directory('build').createSync(recursive: true);
  File('build/dart-defines.json').writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(out)}\n');
  stdout.writeln('wrote build/dart-defines.json (${out['ENV']}${web ? ', web' : ''}): API_BASE="${out['API_BASE']}"');
}
