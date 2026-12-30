import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/time/clock.dart';
import '../../core/time/course_zone.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart' show knownCoursesProvider;
import '../timetable/personal_timetable.dart';
import '../timetable/timetable_page.dart' show timetableEntries;
import 'home_models.dart';

/// Whether the device and every one of [courses] are at Taiwan's time, for which the server lists today's classes.
bool allOnTaiwanTime(List<CourseSummary> courses, int nowMs) =>
    !CourseZone.of(null).differs(nowMs) && !courses.any((c) => CourseZone.of(c.region).differs(nowMs));

/// [s] with today's classes on the device's clock (SDD §22.103). The server makes that list for Taiwan's: it stays as it is where
/// the device and every course are at that time, else it is made here from the course list, which came with Home.
HomeSummary homeOnOwnClock(WidgetRef ref, HomeSummary s) {
  final nowMs = ref.watch(clockProvider)().millisecondsSinceEpoch + s.offsetMs;
  final courses = ref.watch(knownCoursesProvider);
  if (courses == null) return s;
  if (allOnTaiwanTime(courses, nowMs)) return s;
  final personal = ref.watch(personalTimetableProvider).value?.entries;
  return s.copyWith(today: todayOnOwnClock(courses, personal, nowMs, served: s.today));
}

/// Today's rows of [courses] and [personal] on the device's clock, in the order they begin. Until the hand-added classes are read
/// (null) theirs are the [served] ones.
List<HomeToday> todayOnOwnClock(
  List<CourseSummary> courses,
  List<PersonalEntry>? personal,
  int nowMs, {
  List<HomeToday> served = const [],
}) {
  final today = backendWeekday(deviceTime(nowMs));
  final entries = timetableEntries(
    [
      for (final c in courses)
        if (c.onTimetable(nowMs)) c,
    ],
    personal ?? const [],
    nowMs,
  );
  return [
    if (personal == null) ...served.where((t) => t.personal),
    for (final e in entries)
      if (e.meeting.weekday == today && e.meeting.startTime.isNotEmpty)
        HomeToday(
          courseId: e.personal == null ? e.course.id : '',
          courseTitle: e.course.title,
          meetingId: e.personal?.id ?? e.meeting.id,
          startTime: e.meeting.startTime,
          endTime: e.meeting.endTime,
          periodFrom: e.meeting.periodFrom,
          periodTo: e.meeting.periodTo,
          fromLabel: e.meeting.fromLabel,
          toLabel: e.meeting.toLabel,
          location: e.meeting.location,
          personal: e.personal != null,
          moved: e.inCourse != null,
        ),
  ]..sort((a, b) => a.startTime.compareTo(b.startTime));
}
