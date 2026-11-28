// tool/defines.dart: dart-defines come from api/wrangler.jsonc vars (+ .dev.vars locally), like UniBooks.
import 'package:flutter_test/flutter_test.dart';

import '../../tool/defines.dart';

void main() {
  const jsonc = '''
// comment with a "quote"
{
  "name": "unicou", // trailing comment
  /* block */
  "vars": {
    "SITE_ORIGIN": "https://unicou.example.workers.dev/",
    "TURNSTILE_SITE_KEY": "prod-key",
    "NOTE": "keeps // inside strings",
  },
}
''';

  test('parses JSONC: comments outside strings and trailing commas', () {
    final vars = parseJsonc(jsonc)['vars'] as Map<String, dynamic>;
    expect(vars['NOTE'], 'keeps // inside strings');
    expect(vars['TURNSTILE_SITE_KEY'], 'prod-key');
  });

  test('.dev.vars: later lines win, quotes are stripped', () {
    expect(parseDevVars('A=1\n# x\nB="two"\nA=3\n'), {'A': '3', 'B': 'two'});
  });

  final wranglerVars = parseJsonc(jsonc)['vars'] as Map<String, dynamic>;
  const devVars = {'SITE_ORIGIN': 'http://localhost:8787', 'TURNSTILE_SITE_KEY': 'test-key'};

  test('native production build calls SITE_ORIGIN (no trailing slash)', () {
    expect(defines(wranglerVars: wranglerVars, devVars: devVars, production: true, web: false), {
      'ENV': 'production',
      'API_BASE': 'https://unicou.example.workers.dev',
      'TURNSTILE_SITE_KEY': 'prod-key',
    });
  });

  test('local builds overlay .dev.vars', () {
    expect(defines(wranglerVars: wranglerVars, devVars: devVars, production: false, web: false)['API_BASE'], 'http://localhost:8787');
  });

  test('Web builds are always same origin', () {
    expect(defines(wranglerVars: wranglerVars, devVars: devVars, production: true, web: true)['API_BASE'], '');
  });

  test('a native build without SITE_ORIGIN fails loudly', () {
    expect(() => defines(wranglerVars: const {'SITE_ORIGIN': ''}, production: true, web: false), throwsStateError);
  });
}
