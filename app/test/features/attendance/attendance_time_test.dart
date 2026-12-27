import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/time/course_zone.dart';
import 'package:unicou_app/features/attendance/attendance_labels.dart';

void main() {
  final before = deviceUtcOffset;
  tearDown(() => deviceUtcOffset = before);

  test('attendance times are on the device clock', () {
    final ms = DateTime.utc(2026, 11, 20, 17, 3, 12).millisecondsSinceEpoch;
    expect(clockTime(ms), '01:03:12');
    expect(dateTime(ms), '2026-11-21 01:03');
    deviceUtcOffset = (_) => const Duration(hours: 9);
    expect(clockTime(ms), '02:03:12');
  });
}
