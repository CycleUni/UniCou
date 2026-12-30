import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../l10n/gen/app_localizations.dart';

/// How far the device's clock is ahead of UTC at [ms]. Tests pin it (test/flutter_test_config.dart).
Duration Function(int ms) deviceUtcOffset = systemUtcOffset;

Duration systemUtcOffset(int ms) => DateTime.fromMillisecondsSinceEpoch(ms).timeZoneOffset;

/// The device's clock at [ms]: read its fields only.
DateTime deviceTime(int ms) => DateTime.fromMillisecondsSinceEpoch(ms + deviceUtcOffset(ms).inMilliseconds, isUtc: true);

/// The zones of the course regions (`services/courses/terms.ts`).
const _zones = {
  'tw': 'Asia/Taipei',
  'hk': 'Asia/Hong_Kong',
  'cn': 'Asia/Shanghai',
  'jp': 'Asia/Tokyo',
  'kr': 'Asia/Seoul',
  'us': 'America/New_York',
  'au': 'Australia/Sydney',
  'uk': 'Europe/London',
};

bool _loaded = false;

tz.Location _location(String name) {
  if (!_loaded) {
    tzdata.initializeTimeZones();
    _loaded = true;
  }
  return tz.getLocation(name);
}

String _two(int n) => n.toString().padLeft(2, '0');

String _date(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)}';

String _clock(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// How the times of a course are shown (SDD §22.103): on the device's own clock, with the course's time beside it where that
/// differs, daylight saving time included. The server keeps instants; what a teacher picks is on the device's clock too.
/// Only a weekly pattern (attendance schedules) is on the course's clock, as the classes are.
class CourseZone {
  /// Null or a region this version does not know: Taiwan.
  CourseZone.of(String? region) : region = _zones.containsKey(region) ? region! : 'tw';

  /// By the zone's IANA name; null when no region has it.
  static CourseZone? named(String name) {
    for (final e in _zones.entries) {
      if (e.value == name) return CourseZone.of(e.key);
    }
    return null;
  }

  final String region;

  /// The IANA name.
  String get name => _zones[region]!;

  late final tz.Location _at = _location(name);

  DateTime _course(int ms) => tz.TZDateTime.fromMillisecondsSinceEpoch(_at, ms);

  /// For the pickers only: a DateTime whose fields read as the device's date and time.
  DateTime wall(int ms) {
    final t = deviceTime(ms);
    return DateTime(t.year, t.month, t.day, t.hour, t.minute);
  }

  /// The instant (epoch ms) at which the device's clock shows the fields of [wall].
  int epoch(DateTime wall) {
    final fields = DateTime.utc(wall.year, wall.month, wall.day, wall.hour, wall.minute).millisecondsSinceEpoch;
    // The offset is that of the instant looked for: a first guess tells it, except within hours of a change of the clock.
    final guess = fields - deviceUtcOffset(fields).inMilliseconds;
    return fields - deviceUtcOffset(guess).inMilliseconds;
  }

  /// Like [wall] and [epoch], on the course's clock.
  DateTime courseWall(int ms) {
    final t = _course(ms);
    return DateTime(t.year, t.month, t.day, t.hour, t.minute);
  }

  int courseEpoch(DateTime wall) => tz.TZDateTime(_at, wall.year, wall.month, wall.day, wall.hour, wall.minute).millisecondsSinceEpoch;

  /// `yyyy-MM-dd`.
  String date(int ms) => _date(deviceTime(ms));

  /// `HH:mm`.
  String clock(int ms) => _clock(deviceTime(ms));

  /// `HH:mm:ss`.
  String clockSeconds(int ms) => '${clock(ms)}:${_two(deviceTime(ms).second)}';

  /// `yyyy-MM-dd HH:mm`, without the course's time.
  String dateTime(int ms) => '${date(ms)} ${clock(ms)}';

  /// `MM-dd HH:mm`, without the course's time.
  String shortDateTime(int ms) => dateTime(ms).substring(5);

  /// Whether [a] and [b] are on the same day of the device's clock.
  bool sameDay(int a, int b) => date(a) == date(b);

  /// Calendar days from [from] to [to] on the device's clock.
  int daysBetween(int from, int to) {
    final a = deviceTime(from);
    final b = deviceTime(to);
    return DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  }

  /// The time a sheet or a class is called by when nobody named it (`yyyy-MM-dd HH:mm`, on whatever clock [t] is of).
  static String stamp(DateTime t) => '${_date(t)} ${_clock(t)}';

  /// The device's clock shows another time than the course's at [ms].
  bool differs(int ms) => _course(ms).timeZoneOffset != deviceUtcOffset(ms);

  /// The name of the zone: "Taipei".
  String city(AppLocalizations l) => switch (region) {
    'hk' => l.zoneHongKong,
    'cn' => l.zoneShanghai,
    'jp' => l.zoneTokyo,
    'kr' => l.zoneSeoul,
    'us' => l.zoneNewYork,
    'au' => l.zoneSydney,
    'uk' => l.zoneLondon,
    _ => l.zoneTaipei,
  };

  /// [shown], a text of [ms] on the device's clock, with the course's time after it where that differs. The course's date is
  /// left out when it is the same.
  String withCourse(AppLocalizations l, int ms, String shown) => differs(ms) ? l.zoneWithCourse(shown, courseTime(l, ms)) : shown;

  /// `HH:mm (Taipei)`, with the date before it when the device has another one.
  String courseTime(AppLocalizations l, int ms) {
    final t = _course(ms);
    final day = _date(t);
    return l.zoneTimeIn(day == date(ms) ? _clock(t) : '${day.substring(5)} ${_clock(t)}', city(l));
  }

  /// "Course time 10:32 (Taipei)", for the small line under a field, a button or a value that shows [ms] on the device's
  /// clock; null when the two do not differ. [withCourse] is for running text only.
  String? note(AppLocalizations l, int ms) => differs(ms) ? l.zoneCourseTime(courseTime(l, ms)) : null;

  /// `yyyy-MM-dd HH:mm` ([withCourse]).
  String text(AppLocalizations l, int ms) => withCourse(l, ms, dateTime(ms));

  /// `MM-dd HH:mm` ([withCourse]).
  String shortText(AppLocalizations l, int ms) => withCourse(l, ms, shortDateTime(ms));

  @override
  bool operator ==(Object other) => other is CourseZone && other.region == region;

  @override
  int get hashCode => region.hashCode;
}
