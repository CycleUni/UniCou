import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/time/course_zone.dart';
import 'package:unicou_app/l10n/gen/app_localizations_en.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';

int _utc(int y, int m, int d, [int h = 0, int min = 0]) => DateTime.utc(y, m, d, h, min).millisecondsSinceEpoch;

void main() {
  final zh = AppLocalizationsZh();
  final before = deviceUtcOffset;
  tearDown(() => deviceUtcOffset = before);

  test('a device on the same clock sees the time alone', () {
    expect(CourseZone.of('tw').text(zh, _utc(2030, 1, 2, 1, 30)), '2030-01-02 09:30');
    expect(CourseZone.of('hk').text(zh, _utc(2030, 1, 2, 1, 30)), '2030-01-02 09:30', reason: 'another zone, the same time');
    expect(CourseZone.of(null), CourseZone.of('tw'));
    expect(CourseZone.of('xx'), CourseZone.of('tw'));
  });

  test('a device on another clock sees its own time too, with the date only when that differs', () {
    deviceUtcOffset = (_) => const Duration(hours: 9);
    expect(CourseZone.of('tw').text(zh, _utc(2030, 1, 2, 2)), '2030-01-02 10:00（台北）· 你的時間 11:00');
    expect(CourseZone.of('tw').shortText(AppLocalizationsEn(), _utc(2030, 1, 2, 15, 30)), '01-02 23:30 (Taipei) · your time 01-03 00:30');
    deviceUtcOffset = (_) => const Duration(hours: -5);
    expect(CourseZone.of('tw').text(zh, _utc(2030, 1, 2, 2)), '2030-01-02 10:00（台北）· 你的時間 01-01 21:00');
  });

  test('daylight saving time counts, both ways', () {
    final us = CourseZone.of('us');
    expect(us.dateTime(_utc(2027, 1, 15, 15)), '2027-01-15 10:00');
    expect(us.dateTime(_utc(2027, 7, 15, 14)), '2027-07-15 10:00');
    expect(us.epoch(DateTime(2027, 1, 15, 10)), _utc(2027, 1, 15, 15));
    expect(us.epoch(DateTime(2027, 7, 15, 10)), _utc(2027, 7, 15, 14));
    expect(CourseZone.of('uk').clock(_utc(2027, 7, 1, 12)), '13:00');
    expect(CourseZone.of('au').clock(_utc(2027, 1, 1)), '11:00');
    // The same distance to the device in winter only.
    deviceUtcOffset = (_) => const Duration(hours: -5);
    expect(us.differs(_utc(2027, 1, 15)), isFalse);
    expect(us.differs(_utc(2027, 7, 15)), isTrue);
  });

  test('every region gives back the time that was picked', () {
    for (final r in ['tw', 'hk', 'cn', 'jp', 'kr', 'us', 'au', 'uk']) {
      final z = CourseZone.of(r);
      final ms = _utc(2027, 5, 3, 4, 5);
      expect(z.epoch(z.wall(ms)), ms, reason: r);
    }
  });

  test('days are counted on the course clock', () {
    final tw = CourseZone.of('tw');
    expect(tw.sameDay(_utc(2030, 1, 1, 15, 59), _utc(2030, 1, 1, 16)), isFalse);
    expect(tw.daysBetween(_utc(2030, 1, 1, 15, 59), _utc(2030, 1, 1, 16)), 1);
    // 23 hours, across the start of daylight saving time.
    expect(CourseZone.of('us').daysBetween(_utc(2027, 3, 14, 5), _utc(2027, 3, 15, 4)), 1);
  });
}
