import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/friends/friends_repository.dart';
import 'package:unicou_app/features/scan/scan_target.dart';
import 'package:unicou_app/shared/projector/projector_qr.dart';

void main() {
  final site = Uri.parse('https://unicou.app/');
  const pass = '0b2d6f0e-1111-4222-8333-444455556666.1797648694634.0123456789abcdef0123456789abcdef';
  const share = '0123456789_abcdefghijklmnopqrstuvwxyz-ABCDE';
  String? at(String raw, [Uri? s]) => switch (parseScan(raw, site: s ?? site)) {
    ScannedPage(:final location) => location,
    ScannedBarePass(:final pass) => 'pass $pass',
    null => null,
  };

  test('every QR the app draws leads to its page', () {
    for (final s in [site, Uri.parse('https://school.example/app/')]) {
      expect(
        at('${checkInLink(s, 'c1', 'a1', code: '120034', expiresAt: 99)}', s),
        '/courses/c1/attendance/check-in?sheet=a1&code=120034&exp=99',
      );
      expect(at('${checkInLink(s, 'c1', 'a1')}', s), '/courses/c1/attendance/check-in?sheet=a1');
      expect(at('${joinCourseLink(s, code: 'ABC234')}', s), '/courses/join?code=ABC234');
      expect(at('${sharedSetLink(s, share)}', s), '/shared-questions?key=$share');
      expect(at('${profileLink(s, 'ya.ting')}', s), '/@ya.ting');
      expect(at('${profileLink(s, 'ya.ting', pass: pass)}', s), '/@ya.ting?pass=$pass');
    }
    expect(at(' $pass '), 'pass $pass');
  });

  test('other sites, other pages and other text lead nowhere', () {
    for (final raw in [
      'https://www.threads.net/@ya.ting',
      'https://unicou.app.evil.example/courses/join?code=ABC234',
      'https://unicou.app:8443/@ya.ting',
      'https://unicou.app/me/security',
      'https://unicou.app/shared-questions',
      'https://unicou.app/shared-questions?key=short',
      'https://unicou.app/shared-questions?key=$share%26x',
      'https://evil.example/shared-questions?key=$share',
      'https://unicou.app/api/v1/logout',
      'https://unicou.app/x/@ya.ting',
      'https://unicou.app/courses/c1/attendance/check-in',
      'https://unicou.app/courses/c1%2F..%2F..%2Fme/attendance/check-in?sheet=a1',
      'https://unicou.app/courses/c1/attendance/check-in?sheet=a1%26x=1',
      'javascript:alert(1)',
      'WIFI:S:Classroom;T:WPA;P:secret;;',
      '@ya.ting',
      'hello',
      '',
    ]) {
      expect(at(raw), isNull, reason: raw);
    }
    // A code that is not digits is left out; the check-in page then asks for it.
    expect(at('https://unicou.app/courses/c1/attendance/check-in?sheet=a1&code=1%262&exp=9'), '/courses/c1/attendance/check-in?sheet=a1');
  });
}
