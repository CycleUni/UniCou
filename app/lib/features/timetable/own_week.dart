import '../../core/time/course_zone.dart';
import '../courses/course_models.dart';

/// A meeting on the device's clock ([ownMeetings]).
class OwnMeeting {
  const OwnMeeting(this.meeting, {this.moved = false, this.afterMidnight = false});

  /// Weekday and times are the device's; the periods stay those of the course.
  final CourseMeeting meeting;

  /// The course is on another clock: [meeting] says other times than the course's own table.
  final bool moved;

  /// The rest of a class that began the evening before.
  final bool afterMidnight;
}

String _hhmm(int minute) => '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

/// [m], a weekly class on the clock of its course ([region]), on the device's clock in the week of [nowMs] (daylight saving time
/// moves it by an hour in some weeks). One that runs past midnight there is two: until 24:00, and the rest on the next day.
List<OwnMeeting> ownMeetings(CourseMeeting m, String? region, int nowMs) {
  if (m.startTime.isEmpty || m.endTime.isEmpty) return [OwnMeeting(m)];
  final zone = CourseZone.of(region);
  final today = zone.courseWall(nowMs);
  // Its day in the course's week, which begins on Monday.
  final shift = (m.weekday + 6) % 7 - (today.weekday - 1);
  final start = zone.courseEpoch(DateTime(today.year, today.month, today.day + shift, 0, m.startMinute));
  if (!zone.differs(start)) return [OwnMeeting(m)];
  final from = zone.wall(start);
  final fromMin = from.hour * 60 + from.minute;
  final length = m.endMinute - m.startMinute;
  final toMin = fromMin + (length > 0 ? length : length + 24 * 60);
  final day = from.weekday % 7;
  CourseMeeting at(int weekday, int a, int b) => CourseMeeting(
    id: m.id,
    weekday: weekday,
    periodFrom: m.periodFrom,
    periodTo: m.periodTo,
    startTime: _hhmm(a),
    endTime: _hhmm(b),
    fromLabel: m.fromLabel,
    toLabel: m.toLabel,
    location: m.location,
  );
  if (toMin <= 24 * 60) return [OwnMeeting(at(day, fromMin, toMin), moved: true)];
  return [
    OwnMeeting(at(day, fromMin, 24 * 60), moved: true),
    OwnMeeting(at((day + 1) % 7, 0, toMin - 24 * 60), moved: true, afterMidnight: true),
  ];
}
