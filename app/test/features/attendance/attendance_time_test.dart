import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/attendance/attendance_labels.dart';

void main() {
  test('attendance times are Taipei ones, whatever zone the device is in', () {
    final ms = DateTime.utc(2026, 11, 20, 17, 3, 12).millisecondsSinceEpoch;
    expect(taipeiClock(ms), '01:03:12');
    expect(taipeiDateTime(ms), '2026-11-21 01:03');
  });
}
