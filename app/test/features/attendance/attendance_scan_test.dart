import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/attendance/attendance_repository.dart';
import 'package:unicou_app/features/attendance/attendance_scan.dart';

AttendanceScan parse(String raw) => parseAttendanceScan(raw, courseId: 'c1', sheetId: 'a1', digits: 6);

void main() {
  group('parseAttendanceScan', () {
    test('the projector QR of this sheet gives its code and expiry', () {
      final r = parse('https://unicou.app/courses/c1/attendance/check-in?sheet=a1&code=120034&exp=1700000000000');
      expect(r, isA<ScannedCode>());
      expect((r as ScannedCode).code, '120034');
      expect(r.expiresAt, 1700000000000);
    });

    test('route mode prefix (/app/) is fine', () {
      expect(parse('https://x.example/app/courses/c1/attendance/check-in?sheet=a1&code=000001&exp=5'), isA<ScannedCode>());
    });

    test('another sheet or course is told apart from a stray QR', () {
      expect(parse('https://unicou.app/courses/c1/attendance/check-in?sheet=a2&code=120034&exp=5'), isA<ScannedOtherSheet>());
      expect(parse('https://unicou.app/courses/c9/attendance/check-in?sheet=a1&code=120034&exp=5'), isA<ScannedOtherSheet>());
    });

    test('not a check-in QR with a code', () {
      for (final raw in [
        'hello',
        'https://unicou.app/@amy?pass=abc',
        'javascript:alert(1)',
        'https://unicou.app/courses/c1/attendance/check-in?sheet=a1',
        'https://unicou.app/courses/c1/attendance/check-in?sheet=a1&code=12a034&exp=5',
        'https://unicou.app/courses/c1/attendance/check-in?sheet=a1&code=1234567&exp=5',
        'https://unicou.app/courses/c1/attendance/check-in/x?sheet=a1&code=120034&exp=5',
      ]) {
        expect(parse(raw), isA<ScannedNotCheckIn>(), reason: raw);
      }
    });
  });

  group('AttendanceCodeBatch', () {
    test('clock offset from the round trip midpoint, slot lookup and when to refetch', () {
      final b = AttendanceCodeBatch.fromJson(
        {
          'server_now': 10500,
          'step_ms': 10000,
          'grace_ms': 5000,
          'codes': [
            for (var i = 0; i < 6; i++) {'code': '00000$i', 'starts_at': 10000 + i * 10000, 'ends_at': 20000 + i * 10000},
          ],
        },
        sentAt: 900,
        receivedAt: 1100,
      );
      expect(b.offsetMs, 10500 - 1000);
      expect(b.at(15000)!.code, '000000');
      expect(b.at(20000)!.code, '000001');
      expect(b.at(70000), isNull);
      // 15 s before the last slot ends.
      expect(b.refreshAt, 70000 - 15000);
    });

    test('a short batch (the sheet closes soon) refetches halfway', () {
      final b = AttendanceCodeBatch.fromJson(
        {
          'server_now': 100,
          'step_ms': 10000,
          'grace_ms': 5000,
          'codes': [
            {'code': '120034', 'starts_at': 0, 'ends_at': 8000},
          ],
        },
        sentAt: 0,
        receivedAt: 200,
      );
      expect(b.offsetMs, 0);
      expect(b.at(100)!.code, '120034');
      expect(b.at(8000), isNull);
      expect(b.refreshAt, 8000 - 4000);
    });
  });
}
