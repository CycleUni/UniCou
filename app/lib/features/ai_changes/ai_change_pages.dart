/// Which page shows a change of which kind (`MCP_TARGETS` of the API). The one place to say so.
enum AiChangePage {
  // The person's own.
  timetable({'timetable', 'friend'}),
  questionSets({'question_set'}),
  study({'review', 'study_plan'}),
  notifications({'notifications'}),
  periods({'periods'}),
  calendar({'calendar'}),
  privacy({'block'}),

  /// Also what the admin console changed, and anything this build does not know.
  profile({
    'profile',
    'admin_user',
    'admin_teacher',
    'admin_course',
    'admin_school',
    'admin_report',
    'admin_notice',
    'admin_periods',
  }, rest: true),

  // A course's tabs.
  live({'live'}),
  activities({'activity', 'folder'}),
  attendance({'attendance', 'schedule'}),
  assignments({'assignment', 'submission'}),
  announcements({'announcement'}),
  discussions({'discussion', 'message'}),
  roster({'group', 'member', 'staff', 'roster'}),
  stats({'grade', 'grade_scheme', 'alert'}),

  /// Also a course's own period table, and anything this build does not know.
  settings({'course', 'membership', 'periods'}, rest: true);

  const AiChangePage(this.targets, {this.rest = false});
  final Set<String> targets;

  /// Takes the kinds no other page of its half shows.
  final bool rest;

  static const own = {timetable, questionSets, study, notifications, periods, calendar, privacy, profile};
  static const account = {notifications, periods, calendar, privacy, profile};
  static const course = {live, activities, attendance, assignments, announcements, discussions, roster, stats, settings};

  bool shows(String target) {
    if (targets.contains(target)) return true;
    return rest && !(own.contains(this) ? own : course).any((p) => p.targets.contains(target));
  }
}

/// The pages whose changes a course tab ([path]) tells about; empty where this person has none. The phone's hub speaks for the tabs
/// behind it. Students see only what they changed themselves, so only the tabs where they can.
Set<AiChangePage> aiPagesOfCourseTab(String path, {required bool staff}) {
  const all = AiChangePage.course;
  if (!staff) {
    return switch (path) {
      'assignments' => const {AiChangePage.assignments},
      'discussions' => const {AiChangePage.discussions},
      // Their group and their place in the course have no tab of their own.
      'settings' || 'hub' => const {AiChangePage.settings, AiChangePage.roster},
      _ => const {},
    };
  }
  if (path == 'hub') return const {AiChangePage.activities, AiChangePage.roster, AiChangePage.stats, AiChangePage.settings};
  return all.where((p) => p.name == path).toSet();
}
