import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../l10n/gen/app_localizations.dart';

/// How far the device's clock is ahead of UTC at [ms]. Tests pin it (test/flutter_test_config.dart).
Duration Function(int ms) deviceUtcOffset = systemUtcOffset;

Duration systemUtcOffset(int ms) => DateTime.fromMillisecondsSinceEpoch(ms).timeZoneOffset;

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

/// The clock a course runs by (SDD §22.103): that of its region, daylight saving time included. Deadlines and exam times are
/// written and picked in it, so everyone in the class reads the same time; a device on another clock gets its own beside it.
class CourseZone {
  /// Null or a region this version does not know: Taiwan.
  CourseZone.of(String? region) : region = _zones.containsKey(region) ? region! : 'tw';

  final String region;

  late final tz.Location _at = _location(_zones[region]!);

  DateTime _fields(int ms) => tz.TZDateTime.fromMillisecondsSinceEpoch(_at, ms);

  static DateTime _device(int ms) => DateTime.fromMillisecondsSinceEpoch(ms + deviceUtcOffset(ms).inMilliseconds, isUtc: true);

  /// For the pickers only: a DateTime whose fields read as the course's date and time (it is no instant).
  DateTime wall(int ms) {
    final t = _fields(ms);
    return DateTime(t.year, t.month, t.day, t.hour, t.minute);
  }

  /// The instant (epoch ms) at which the course's clock shows the fields of [wall].
  int epoch(DateTime wall) => tz.TZDateTime(_at, wall.year, wall.month, wall.day, wall.hour, wall.minute).millisecondsSinceEpoch;

  /// `yyyy-MM-dd`.
  String date(int ms) => _date(_fields(ms));

  /// `HH:mm`.
  String clock(int ms) => _clock(_fields(ms));

  /// `HH:mm:ss`.
  String clockSeconds(int ms) => '${clock(ms)}:${_two(_fields(ms).second)}';

  /// `yyyy-MM-dd HH:mm`, without the device's own time.
  String dateTime(int ms) => '${date(ms)} ${clock(ms)}';

  /// `MM-dd HH:mm`, without the device's own time.
  String shortDateTime(int ms) => dateTime(ms).substring(5);

  /// Whether [a] and [b] are on the same day of the course's clock.
  bool sameDay(int a, int b) => date(a) == date(b);

  /// Calendar days from [from] to [to] on the course's clock.
  int daysBetween(int from, int to) {
    final a = _fields(from);
    final b = _fields(to);
    return DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  }

  /// The device's clock shows another time than the course's at [ms].
  bool differs(int ms) => _fields(ms).timeZoneOffset != deviceUtcOffset(ms);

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

  /// [shown], a text of [ms] on the course's clock, with the zone and the device's own time after it where that differs.
  /// The device's date is left out when it is the same.
  String withOwn(AppLocalizations l, int ms, String shown) {
    if (!differs(ms)) return shown;
    final own = _device(ms);
    final day = _date(own);
    return l.zoneWithOwn(shown, city(l), day == date(ms) ? _clock(own) : '${day.substring(5)} ${_clock(own)}');
  }

  /// `yyyy-MM-dd HH:mm` ([withOwn]).
  String text(AppLocalizations l, int ms) => withOwn(l, ms, dateTime(ms));

  /// `MM-dd HH:mm` ([withOwn]).
  String shortText(AppLocalizations l, int ms) => withOwn(l, ms, shortDateTime(ms));

  @override
  bool operator ==(Object other) => other is CourseZone && other.region == region;

  @override
  int get hashCode => region.hashCode;
}
