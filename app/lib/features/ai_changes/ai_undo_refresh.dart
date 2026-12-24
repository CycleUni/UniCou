import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;

import '../../core/auth/session.dart';
import '../alerts/alerts_repository.dart';
import '../alerts/early_warning.dart' show earlyWarningProvider;
import '../announcements/announcement_detail.dart' show announcementProvider;
import '../assignments/assignments_repository.dart' show assignmentsProvider;
import '../attendance/attendance_repository.dart' show myAttendanceProvider;
import '../attendance/attendance_schedules_page.dart' show attendanceSchedulesProvider;
import '../attendance/attendance_summary_page.dart' show attendanceSummaryProvider;
import '../courses/courses_repository.dart' show courseProvider, coursesProvider, foldersProvider;
import '../discussions/discussions_repository.dart' show discussionTopicProvider, messageThreadProvider, messageThreadsProvider;
import '../friends/friends_repository.dart' show friendsProvider;
import '../grades/grades_repository.dart' show gradeSchemeProvider, myGradeProvider;
import '../questions/question_sets_repository.dart' show questionSetProvider, questionSetsProvider;
import '../roster/groups_repository.dart' show groupsProvider;
import '../roster/tas_repository.dart' show staffProvider, tasProvider;
import '../safety/safety_repository.dart' show blockedUsersProvider;
import '../study/study_plan.dart' show studyPlanProvider;
import '../study/study_repository.dart' show reviewBookProvider, reviewQueueProvider;
import '../timetable/calendar_feed.dart' show calendarFeedProvider;
import '../timetable/personal_timetable.dart' show personalTimetableProvider;

/// A change of kind [target] was taken back: what is on screen of it is read again. Only providers in use ask the server. The lists
/// that pages keep themselves listen on their own (`listenAiUndone`).
void refreshAfterAiUndo(ProviderContainer container, String? courseId, String target) {
  if (courseId == null) {
    if (const {'profile', 'notifications', 'periods'}.contains(target)) unawaited(container.read(sessionProvider).refreshMe());
  }
  final stale = <ProviderOrFamily>[
    if (courseId == null)
      ...switch (target) {
        'timetable' => [personalTimetableProvider],
        'friend' => [friendsProvider],
        'block' => [blockedUsersProvider, friendsProvider],
        'calendar' => [calendarFeedProvider],
        'question_set' => [questionSetsProvider, questionSetProvider],
        'review' => [reviewQueueProvider, reviewBookProvider],
        'study_plan' => [studyPlanProvider],
        // A course that was left or copied is not in reach of the course's own notice.
        'course' || 'membership' => [coursesProvider],
        _ => const [],
      }
    else
      ...switch (target) {
        'folder' => [foldersProvider(courseId)],
        'assignment' || 'submission' => [assignmentsProvider(courseId)],
        'announcement' => [announcementProvider],
        'discussion' => [discussionTopicProvider],
        'message' => [messageThreadsProvider(courseId), messageThreadProvider],
        'attendance' => [attendanceSummaryProvider(courseId), myAttendanceProvider(courseId)],
        'schedule' => [attendanceSchedulesProvider(courseId)],
        'group' => [groupsProvider(courseId)],
        'staff' => [staffProvider(courseId), tasProvider(courseId)],
        'grade' || 'grade_scheme' => [gradeSchemeProvider(courseId), myGradeProvider(courseId)],
        'alert' => [alertListProvider(courseId), earlyWarningProvider(courseId)],
        // The frame's title, the timetable and the course list come from these.
        'course' || 'membership' || 'periods' => [courseProvider(courseId), coursesProvider],
        _ => const [],
      },
  ];
  stale.forEach(container.invalidate);
}
