import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/friends/friends_repository.dart';
import 'package:unicou_app/features/friends/site_base.dart';

const token = '01900000-0000-7000-8000-0000000000f1.59000000.0123456789abcdef0123456789abcdef';

void main() {
  test('usernames follow the server rules', () {
    expect(normaliseUsername('  @Ken.Chou '), 'ken.chou');
    for (final ok in ['ken', 'ken.chou', 'k_9', 'a' * 20]) {
      expect(isValidUsername(ok), isTrue, reason: ok);
    }
    for (final bad in ['ke', 'a' * 21, '.ken', 'ken.', 'ke..n', 'Ken', 'ken-chou', 'ken chou', '周']) {
      expect(isValidUsername(bad), isFalse, reason: bad);
    }
  });

  test('share links: <site base>/@username, with ?pass= for the QR', () {
    expect(profileLink(Uri.parse('https://unicou.test/'), 'ken').toString(), 'https://unicou.test/@ken');
    expect(profileLink(Uri.parse('https://x.test/app/'), 'ken').toString(), 'https://x.test/app/@ken');
    expect(profileLink(Uri.parse('https://unicou.test/'), 'ken', pass: token).toString(), 'https://unicou.test/@ken?pass=$token');
  });

  test('site base: the page base on the Web, the API origin on native', () {
    expect(siteBase(page: Uri.parse('https://x.test/app/courses?x=1')).toString(), 'https://x.test/app/');
    expect(siteBase(page: Uri.parse('https://x.test/')).toString(), 'https://x.test/');
    expect(siteBase(apiBase: 'https://unicou.example').toString(), 'https://unicou.example/');
    expect(siteBase(apiBase: 'http://localhost:8787').toString(), 'http://localhost:8787/');
  });

  test('scanned codes: pass link → pass, profile link → profile, bare token → pass, else nothing', () {
    final pass = parseFriendScan('https://unicou.test/@lin.wei?pass=$token');
    expect(pass, isA<ScannedPass>().having((p) => p.pass, 'pass', token).having((p) => p.username, 'username', 'lin.wei'));
    final routeMode = parseFriendScan('https://x.test/app/%40Lin.Wei');
    expect(routeMode, isA<ScannedProfile>().having((p) => p.username, 'username', 'lin.wei'));
    expect(parseFriendScan(token), isA<ScannedPass>());
    expect(parseFriendScan('https://example.com/about'), isNull);
    expect(parseFriendScan('hello'), isNull);
    expect(parseFriendScan('https://unicou.test/@a..b'), isNull);
  });
}
