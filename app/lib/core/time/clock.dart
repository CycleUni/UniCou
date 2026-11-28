import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The device clock; tests override it to pin "now" (home highlights, the timetable's now line).
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Asia/Taipei wall clock (fixed UTC+8, Taiwan has no DST), the zone of course meeting times
/// (SDD §22.10). Returned as a UTC DateTime whose fields read as Taipei time.
DateTime taipeiTime(int epochMs) => DateTime.fromMillisecondsSinceEpoch(epochMs + 8 * 3600000, isUtc: true);

/// Backend weekday numbering: 0 = Sunday … 6 = Saturday.
int backendWeekday(DateTime t) => t.weekday % 7;

int minuteOfDayOf(DateTime t) => t.hour * 60 + t.minute;
