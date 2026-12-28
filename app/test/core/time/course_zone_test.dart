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

  test('a device on another clock sees its own time first, with the course date only when that differs', () {
    deviceUtcOffset = (_) => const Duration(hours: 9);
    expect(CourseZone.of('tw').text(zh, _utc(2030, 1, 2, 2)), '2030-01-02 11:00 · 課程時間 10:00（台北）');
    expect(CourseZone.of('tw').shortText(AppLocalizationsEn(), _utc(2030, 1, 2, 15, 30)), '01-03 00:30 · course time 01-02 23:30 (Taipei)');
    expect(CourseZone.of('tw').note(zh, _utc(2030, 1, 2, 2)), '課程時間 10:00（台北）');
    expect(CourseZone.of('jp').note(zh, _utc(2030, 1, 2, 2)), isNull);
    deviceUtcOffset = (_) => const Duration(hours: -5);
    expect(CourseZone.of('tw').text(zh, _utc(2030, 1, 2, 2)), '2030-01-01 21:00 · 課程時間 01-02 10:00（台北）');
  });

  test('daylight saving time of the course counts, both ways', () {
    final us = CourseZone.of('us');
    expect(us.courseWall(_utc(2027, 1, 15, 15)), DateTime(2027, 1, 15, 10));
    expect(us.courseWall(_utc(2027, 7, 15, 14)), DateTime(2027, 7, 15, 10));
    expect(us.courseEpoch(DateTime(2027, 1, 15, 10)), _utc(2027, 1, 15, 15));
    expect(us.courseEpoch(DateTime(2027, 7, 15, 10)), _utc(2027, 7, 15, 14));
    expect(CourseZone.of('uk').courseTime(zh, _utc(2027, 7, 1, 12)), '13:00（倫敦）');
    expect(CourseZone.of('au').courseTime(zh, _utc(2027, 1, 1)), '11:00（雪梨）');
    // The same distance to the device in winter only.
    deviceUtcOffset = (_) => const Duration(hours: -5);
    expect(us.differs(_utc(2027, 1, 15)), isFalse);
    expect(us.differs(_utc(2027, 7, 15)), isTrue);
  });

  test('what is picked is on the device clock, daylight saving time of the device included', () {
    // New York: EDT until 2027-11-07 06:00 UTC, then EST.
    deviceUtcOffset = (ms) => Duration(hours: ms < _utc(2027, 11, 7, 6) ? -4 : -5);
    final z = CourseZone.of('tw');
    expect(z.epoch(DateTime(2027, 11, 6, 23, 59)), _utc(2027, 11, 7, 3, 59));
    expect(z.epoch(DateTime(2027, 11, 7, 3)), _utc(2027, 11, 7, 8));
    for (final h in [-5, 0, 5, 9]) {
      deviceUtcOffset = (_) => Duration(hours: h, minutes: 30);
      expect(z.epoch(z.wall(_utc(2027, 5, 3, 4, 5))), _utc(2027, 5, 3, 4, 5));
    }
  });

  test('zones by name', () {
    expect(CourseZone.named('America/New_York'), CourseZone.of('us'));
    expect(CourseZone.named('Europe/Paris'), isNull);
    for (final r in ['tw', 'hk', 'cn', 'jp', 'kr', 'us', 'au', 'uk']) {
      expect(CourseZone.named(CourseZone.of(r).name), CourseZone.of(r));
    }
  });

  test('days are counted on the device clock', () {
    final us = CourseZone.of('us');
    expect(us.sameDay(_utc(2030, 1, 1, 15, 59), _utc(2030, 1, 1, 16)), isFalse);
    expect(us.daysBetween(_utc(2030, 1, 1, 15, 59), _utc(2030, 1, 1, 16)), 1);
  });
}
