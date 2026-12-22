/// One term of a region's calendar (SDD §22.62). [code] is written the region's own way ("115-1", "Fall 2026",
/// "2026 S1") and shown as is; [startsAt]/[endsAt] are epoch ms.
class Term {
  const Term({required this.code, required this.startsAt, required this.endsAt});

  factory Term.fromJson(Map<String, dynamic> j) =>
      Term(code: j['code'] as String, startsAt: (j['starts_at'] as num).toInt(), endsAt: (j['ends_at'] as num).toInt());

  final String code;
  final int startsAt;
  final int endsAt;
}

/// A preset term calendar: the terms a course may be put in now, the current one (the default) or the next.
class RegionTerms {
  const RegionTerms({required this.id, required this.current, required this.next});

  factory RegionTerms.fromJson(Map<String, dynamic> j) => RegionTerms(
    id: j['id'] as String,
    current: Term.fromJson(j['current'] as Map<String, dynamic>),
    next: Term.fromJson(j['next'] as Map<String, dynamic>),
  );

  final String id;
  final Term current;
  final Term next;

  /// The choices for a course whose term is [own] (null for a new one): current and next, and [own] first when it
  /// is neither (an earlier term, or a school's own term string), so saving the course as it is keeps it.
  List<String> choicesFor(String? own) => [
    if (own != null && own.isNotEmpty && own != current.code && own != next.code) own,
    current.code,
    next.code,
  ];
}

/// Hours each region's clock is ahead of UTC outside daylight saving time (the zones of `services/courses/terms.ts`).
const _standardOffset = {'tw': 8, 'hk': 8, 'cn': 8, 'jp': 9, 'kr': 9, 'us': -5, 'au': 10, 'uk': 0};
int _offsetMs(String? region) => (_standardOffset[region] ?? 8) * Duration.millisecondsPerHour;

DateTime _dayOf(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  return DateTime.utc(t.year, t.month, t.day);
}

/// The day a course bound stands for in [region] (null or unknown: Taiwan), never the device's day. A bound is always
/// local midnight, so the nearest midnight of the standard clock is the right day with or without daylight saving time.
/// The result is a UTC DateTime whose fields read as the date.
DateTime regionDay(String? region, int midnightMs) => _dayOf(midnightMs + _offsetMs(region) + 12 * Duration.millisecondsPerHour);

/// The day it is in [region] at [nowMs]; in the first hour of a daylight saving day this may still be the day before.
DateTime regionToday(String? region, int nowMs) => _dayOf(nowMs + _offsetMs(region));
