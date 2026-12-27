// Which addresses open the installed App: what the site's files claim, and what the apps claim back.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/friends/friends_repository.dart';
import 'package:unicou_app/shared/projector/projector_qr.dart';

final site = Uri.parse('https://unicou.app/');

/// The links the App puts in QR codes and share sheets.
final opensApp = [
  joinCourseLink(site, code: 'ABC123'),
  checkInLink(site, 'c1', 'a1', code: '120034', expiresAt: 1),
  sharedSetLink(site, 'token'),
  profileLink(site, 'lin', pass: 'token'),
  profileLink(site, 'lin'),
];

/// Addresses the App must leave alone: sign-in callbacks, the other sites on this origin and ordinary App pages.
final staysInBrowser = [
  for (final p in [
    '/',
    '/login',
    '/courses',
    '/courses/c1',
    '/courses/c1/exam/a1',
    '/courses/c1/attendance',
    '/exam-session',
    '/auth/callback',
    '/api/v1/auth/sso/callback',
    '/mcp',
    '/admin/',
    '/about/',
    '/demo/',
  ])
    site.resolve(p),
];

/// An Apple path pattern as a whole-path regex (`*` is any run of characters).
RegExp pathPattern(String pattern) => RegExp('^${pattern.split('*').map(RegExp.escape).join('.*')}\$');

void main() {
  test('the Apple file claims the QR links and nothing else', () {
    final file = jsonDecode(File('../site/well-known/apple-app-site-association').readAsStringSync()) as Map<String, dynamic>;
    final detail = ((file['applinks'] as Map)['details'] as List).single as Map;
    expect(detail['appIDs'], ['B77T3HT7Y9.com.cycleuni.unicou']);
    final claimed = [for (final c in detail['components'] as List) pathPattern((c as Map)['/'] as String)];
    bool opens(Uri link) => claimed.any((p) => p.hasMatch(link.path));
    for (final link in opensApp) {
      expect(opens(link), isTrue, reason: '$link');
    }
    for (final link in staysInBrowser) {
      expect(opens(link), isFalse, reason: '$link');
    }
  });

  test('the iOS app claims the site', () {
    final entitlements = File('ios/Runner/Runner.entitlements').readAsStringSync();
    expect(entitlements, contains('<string>applinks:unicou.app</string>'));
    expect(entitlements, contains('<string>webcredentials:cycleuni.com</string>'));
    expect(File('ios/Runner/Info.plist').readAsStringSync(), matches(RegExp(r'<key>FlutterDeepLinkingEnabled</key>\s*<true/>')));
  });
}
