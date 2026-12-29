// tool/defines.dart: dart-defines come from api/wrangler.jsonc vars (+ .dev.vars locally), like UniBooks.
import 'dart:io';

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
    "GOOGLE_CLIENT_ID": "prod-key",
    "ABOUT_BASE": "https://help.example/about/",
    "PRIVACY_URL": "https://help.example/about/privacy",
    "TERMS_URL": "https://help.example/about/terms",
    "NOTE": "keeps // inside strings",
  },
}
''';

  test('parses JSONC: comments outside strings and trailing commas', () {
    final vars = parseJsonc(jsonc)['vars'] as Map<String, dynamic>;
    expect(vars['NOTE'], 'keeps // inside strings');
    expect(vars['GOOGLE_CLIENT_ID'], 'prod-key');
  });

  test('.dev.vars: later lines win, quotes are stripped', () {
    expect(parseDevVars('A=1\n# x\nB="two"\nA=3\n'), {'A': '3', 'B': 'two'});
  });

  final wranglerVars = parseJsonc(jsonc)['vars'] as Map<String, dynamic>;
  const devVars = {'SITE_ORIGIN': 'http://localhost:8787', 'GOOGLE_CLIENT_ID': 'test-key'};

  test('native production build calls SITE_ORIGIN (no trailing slash)', () {
    expect(defines(wranglerVars: wranglerVars, devVars: devVars, production: true, web: false), {
      'ENV': 'production',
      'ABOUT_BASE': 'https://help.example/about',
      'API_BASE': 'https://unicou.example.workers.dev',
      'GOOGLE_CLIENT_ID': 'prod-key',
      'GOOGLE_IOS_CLIENT_ID': '',
      'APPLE_SERVICES_ID': '',
      'APP_STORE_URL': '',
      'GA_MEASUREMENT_ID': '',
      'GA_GATEWAY_PATH': '',
      'CLARITY_PROJECT_ID': '',
      'CF_WEB_ANALYTICS': '',
      'FCM_PROJECT_ID': '',
      'FCM_WEB_API_KEY': '',
      'FCM_WEB_APP_ID': '',
      'FCM_WEB_SENDER_ID': '',
      'FCM_WEB_VAPID_KEY': '',
    });
  });

  // LegalDocument.url recognises these two addresses and opens them in the help centre's embed mode.
  test('the deployed legal documents are the help centre\'s own terms and privacy pages', () {
    final vars = parseJsonc(File('../api/wrangler.jsonc').readAsStringSync())['vars'] as Map<String, dynamic>;
    expect(vars['TERMS_URL'], '${vars['ABOUT_BASE']}/terms');
    expect(vars['PRIVACY_URL'], '${vars['ABOUT_BASE']}/privacy');
  });

  test('Google sign-in and web analytics ids come from the same vars', () {
    final out = defines(
      wranglerVars: {
        ...wranglerVars,
        'GOOGLE_CLIENT_ID': 'web.apps.googleusercontent.com',
        'GA_MEASUREMENT_ID': 'G-ABC123',
        'GA_GATEWAY_PATH': '/metrics/',
        'CLARITY_PROJECT_ID': 'abc12',
        'APPLE_SERVICES_ID': 'com.cycleuni.unicou.web',
      },
      production: true,
      web: true,
    );
    expect(out, containsPair('GOOGLE_CLIENT_ID', 'web.apps.googleusercontent.com'));
    expect(out, containsPair('GA_MEASUREMENT_ID', 'G-ABC123'));
    expect(out, containsPair('GA_GATEWAY_PATH', '/metrics/'));
    expect(out, containsPair('CLARITY_PROJECT_ID', 'abc12'));
    expect(out, containsPair('APPLE_SERVICES_ID', 'com.cycleuni.unicou.web'));
  });

  test('local builds overlay .dev.vars', () {
    expect(defines(wranglerVars: wranglerVars, devVars: devVars, production: false, web: false)['API_BASE'], 'http://localhost:8787');
  });

  test('Web builds are always same origin', () {
    expect(defines(wranglerVars: wranglerVars, devVars: devVars, production: true, web: true)['API_BASE'], '');
  });

  test('a native release build without the help centre or legal URLs fails and names them', () {
    for (final key in ['ABOUT_BASE', 'PRIVACY_URL', 'TERMS_URL']) {
      expect(
        () => defines(wranglerVars: {...wranglerVars, key: ''}, production: true, web: false),
        throwsA(isA<StateError>().having((e) => e.message, 'message', contains(key))),
      );
    }
  });

  test('a Web build without them still builds, and passes no empty ABOUT_BASE', () {
    final out = defines(wranglerVars: const {'ABOUT_BASE': ''}, production: true, web: true);
    expect(out.containsKey('ABOUT_BASE'), isFalse);
  });

  test('a native build without SITE_ORIGIN fails loudly', () {
    expect(() => defines(wranglerVars: const {'SITE_ORIGIN': ''}, production: true, web: false), throwsStateError);
  });

  test('the version comes from the pubspec, without the build number', () {
    expect(pubspecVersion('name: a\nversion: 1.0.1+3\nenvironment:\n'), '1.0.1');
    expect(() => pubspecVersion('name: a\n'), throwsFormatException);
    expect(defines(wranglerVars: wranglerVars, version: '1.0.1', production: true, web: true)['APP_VERSION'], '1.0.1');
  });

  test('a deployed Web App older than a minimum App version is refused', () {
    Map<String, String> build(String key, String min, {bool web = true, bool production = true}) =>
        defines(wranglerVars: {...wranglerVars, key: min}, version: '1.9.0', production: production, web: web);
    for (final key in ['MIN_APP_VERSION', 'JOIN_STUDENT_NO_MIN_APP_VERSION']) {
      expect(() => build(key, '1.10.0'), throwsA(isA<StateError>().having((e) => e.message, 'message', contains(key))));
      for (final ok in ['', '0.0.0', '1.8.9', '1.9.0']) {
        expect(build(key, ok)['APP_VERSION'], '1.9.0');
      }
      expect(build(key, '1.10.0', web: false)['APP_VERSION'], '1.9.0');
      expect(build(key, '1.10.0', production: false)['APP_VERSION'], '1.9.0');
    }
  });
}
