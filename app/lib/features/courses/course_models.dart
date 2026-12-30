import '../../core/realtime/live_ticket.dart';
import '../periods/period_models.dart';
import 'course_dates.dart';

export '../periods/period_models.dart' show hhmmOf, minuteOfDay;
export 'course_dates.dart';

/// Course-level role (SDD §6.6). `owner` and `ta` are staff.
enum CourseRole { owner, ta, student }

CourseRole courseRoleFromWire(String? r) => switch (r) {
  'owner' => CourseRole.owner,
  'ta' => CourseRole.ta,
  _ => CourseRole.student,
};

extension CourseRoleX on CourseRole {
  bool get isStaff => this != CourseRole.student;
}

/// Weekly meeting (timetable, SDD §22.10): weekday 0 = Sunday … 6 = Saturday and a range of class periods,
/// [periodFrom]…[periodTo] (0-based, inclusive) of the course's effective period table. The times and labels are
/// derived by the server from that table (Asia/Taipei wall clock).
class CourseMeeting {
  const CourseMeeting({
    required this.weekday,
    required this.periodFrom,
    required this.periodTo,
    this.id = '',
    this.startTime = '',
    this.endTime = '',
    this.fromLabel = '',
    this.toLabel = '',
    this.location,
  });

  factory CourseMeeting.fromJson(Map<String, dynamic> j) => CourseMeeting(
    id: j['id'] as String? ?? '',
    weekday: (j['weekday'] as num).toInt(),
    periodFrom: (j['period_from'] as num?)?.toInt() ?? 0,
    periodTo: (j['period_to'] as num?)?.toInt() ?? 0,
    startTime: j['start_time'] as String? ?? '',
    endTime: j['end_time'] as String? ?? '',
    fromLabel: j['from_label'] as String? ?? '',
    toLabel: j['to_label'] as String? ?? '',
    location: j['location'] as String?,
  );

  final String id;
  final int weekday;
  final int periodFrom;
  final int periodTo;

  /// `HH:MM`, from the course's table.
  final String startTime;
  final String endTime;
  final String fromLabel;
  final String toLabel;
  final String? location;

  int get startMinute => minuteOfDay(startTime);
  int get endMinute => minuteOfDay(endTime);

  /// The `PUT /courses/{cid}/meetings` item.
  Map<String, dynamic> toJson() => {
    'weekday': weekday,
    'period_from': periodFrom,
    'period_to': periodTo,
    'location': (location == null || location!.trim().isEmpty) ? null : location!.trim(),
  };
}

List<CourseMeeting> meetingsFromJson(Object? raw) => [
  for (final m in (raw as List<dynamic>? ?? const [])) CourseMeeting.fromJson(Map<String, dynamic>.from(m as Map)),
];

/// `PUT /courses/{cid}/meetings` and `/periods` answer: the course's effective table and its meetings.
class CourseTimetable {
  const CourseTimetable({required this.periods, required this.meetings});

  factory CourseTimetable.fromJson(Map<String, dynamic>? j) =>
      CourseTimetable(periods: PeriodTable.fromJson(j?['periods']), meetings: meetingsFromJson(j?['meetings']));

  final PeriodTable periods;
  final List<CourseMeeting> meetings;
}

/// `GET /courses` row (S-CRS-02).
class CourseSummary {
  const CourseSummary({
    required this.id,
    required this.title,
    required this.role,
    this.semester,
    this.createdAt = 0,
    this.visibleToStudents = true,
    this.meetings = const [],
    this.periods = PeriodTable.builtin,
    this.archivedAt,
    this.ownerName,
    this.isSample = false,
    this.startsAt,
    this.endsAt,
    this.region,
    this.dateMode = CourseDateMode.term,
  });

  factory CourseSummary.fromJson(Map<String, dynamic> j) => CourseSummary(
    id: j['id'] as String,
    title: j['title'] as String,
    semester: j['semester'] as String?,
    role: courseRoleFromWire(j['role'] as String?),
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    visibleToStudents: j['visible_to_students'] as bool? ?? true,
    meetings: meetingsFromJson(j['meetings']),
    periods: PeriodTable.fromJson(j['periods']),
    archivedAt: (j['archived_at'] as num?)?.toInt(),
    ownerName: j['owner_name'] as String?,
    isSample: j['is_sample'] as bool? ?? false,
    startsAt: (j['starts_at'] as num?)?.toInt(),
    endsAt: (j['ends_at'] as num?)?.toInt(),
    region: j['region'] as String?,
    dateMode: courseDateModeFromWire(j['date_mode']),
  );

  final String id;
  final String title;
  final String? semester;
  final CourseRole role;
  final int createdAt;

  /// SDD §22.62: when the course begins and ends (ms), by its term or its own dates; null = no such bound.
  final int? startsAt;
  final int? endsAt;

  /// SDD §22.62: the term calendar its semester is written in (tw, us, …); null = none.
  final String? region;

  /// SDD §22.71.
  final CourseDateMode dateMode;

  /// The term's name, or the days in the course's region.
  CourseDates get dates => CourseDates.of(mode: dateMode, semester: semester, region: region, startsAt: startsAt, endsAt: endsAt);

  /// Whether the course is on the timetable at [nowMs]: only inside its term (one that has not begun, or has ended, is
  /// left out; the daily run archives an ended one).
  bool onTimetable(int nowMs) => (startsAt == null || startsAt! <= nowMs) && (endsAt == null || nowMs < endsAt!);

  /// When the owner archived the course (ms); null = active.
  final int? archivedAt;
  bool get isArchived => archivedAt != null;

  /// A sample course made with one tap (SDD §22.44).
  final bool isSample;

  /// Display name of the course owner (read-only; null when missing or deleted).
  final String? ownerName;

  /// T-CRS-06: false = hidden from students (they no longer get it in their list).
  final bool visibleToStudents;

  /// Sorted by (weekday, first period).
  final List<CourseMeeting> meetings;

  /// The course's effective period table (course → school → built-in).
  final PeriodTable periods;
}

/// `GET /courses/{cid}`. Staff also see `rev` (optimistic lock) and the join code.
class CourseDetail {
  const CourseDetail({
    required this.id,
    required this.title,
    required this.role,
    this.semester,
    this.description,
    this.rev = 0,
    this.joinCode,
    this.joinCodeEnabled = false,
    this.visibleToStudents = true,
    this.studentHistoryEnabled = true,
    this.meetings = const [],
    this.periods = PeriodTable.builtin,
    this.archivedAt,
    this.ownerName,
    this.studentCount,
    this.isPrimary = false,
    this.isSample = false,
    this.region,
    this.startsAt,
    this.endsAt,
    this.dateMode = CourseDateMode.term,
    this.schoolManaged = false,
    this.badges,
    this.liveTicket,
    this.examsToday,
    this.receivedAt = 0,
    this.myStudentNo,
    this.myStudentNoState,
  });

  /// [receivedAt] = local ms when the answer arrived.
  factory CourseDetail.fromJson(Map<String, dynamic> j, {int receivedAt = 0}) => CourseDetail(
    id: j['id'] as String,
    title: j['title'] as String,
    semester: j['semester'] as String?,
    region: j['region'] as String?,
    startsAt: (j['starts_at'] as num?)?.toInt(),
    endsAt: (j['ends_at'] as num?)?.toInt(),
    dateMode: courseDateModeFromWire(j['date_mode']),
    schoolManaged: j['school_managed'] == true,
    description: j['description'] as String?,
    role: courseRoleFromWire(j['role'] as String?),
    rev: (j['rev'] as num?)?.toInt() ?? 0,
    joinCode: j['join_code'] as String?,
    joinCodeEnabled: j['join_code_enabled'] as bool? ?? false,
    visibleToStudents: j['visible_to_students'] as bool? ?? true,
    studentHistoryEnabled: j['student_history_enabled'] as bool? ?? true,
    meetings: meetingsFromJson(j['meetings']),
    periods: PeriodTable.fromJson(j['periods']),
    archivedAt: (j['archived_at'] as num?)?.toInt(),
    ownerName: j['owner_name'] as String?,
    studentCount: (j['student_count'] as num?)?.toInt(),
    // Older servers (one teacher per course) did not send it: the owner was the primary teacher.
    isPrimary: j['is_primary'] as bool? ?? (j['role'] == 'owner'),
    isSample: j['is_sample'] as bool? ?? false,
    badges: j['badges'] is Map ? CourseBadges.fromJson(Map<String, dynamic>.from(j['badges'] as Map)) : null,
    liveTicket: LiveTicket.of(j, 'live_ticket', receivedAt: receivedAt),
    examsToday: j['exams_today'] is List ? [for (final e in j['exams_today'] as List<dynamic>) Map<String, dynamic>.from(e as Map)] : null,
    receivedAt: receivedAt,
    myStudentNo: j['my_student_no'] as String?,
    myStudentNoState: j['my_student_no_state'] as String?,
  );

  final String id;
  final String title;
  final String? semester;

  /// SDD §22.62: the term calendar its semester is written in; null = none.
  final String? region;
  final int? startsAt;
  final int? endsAt;

  /// SDD §22.71.
  final CourseDateMode dateMode;

  /// The term's name, or the days in the course's region.
  CourseDates get dates => CourseDates.of(mode: dateMode, semester: semester, region: region, startsAt: startsAt, endsAt: endsAt);

  /// Staff only: made by the school's roster sync, so its dates follow the term.
  final bool schoolManaged;
  final String? description;
  final CourseRole role;
  final int rev;
  final String? joinCode;
  final bool joinCodeEnabled;

  /// T-CRS-06.
  final bool visibleToStudents;

  /// T-CRS-08 (D-19): students may look back at their own answers and attendance.
  final bool studentHistoryEnabled;

  /// Weekly meetings, sorted by (weekday, first period); every member sees them.
  final List<CourseMeeting> meetings;

  /// The course's effective period table (course → school → built-in); its source says which.
  final PeriodTable periods;

  /// When the owner archived the course (ms); null = active. An archived course is read-only (409
  /// `courses.errArchived` on writes) until the owner restores it.
  final int? archivedAt;
  bool get isArchived => archivedAt != null;

  /// Display name of the course owner (read-only; null when missing or deleted).
  final String? ownerName;

  /// Staff only: active students right now (null for students). 0 = nobody joined yet, so the course asks
  /// its staff to share the join code.
  final int? studentCount;

  /// SDD §22.14: the viewer is the course's primary teacher (only they delete the course or remove a teacher).
  /// Other teachers have role owner too, with this false.
  final bool isPrimary;

  /// A sample course made with one tap (SDD §22.44).
  final bool isSample;

  /// Tab counts brought along when the course page opened (`open=true`); null on any other read.
  final CourseBadges? badges;

  /// A course socket ticket brought along with [badges], for the first connect.
  final LiveTicket? liveTicket;

  /// Students: the exams opened today, brought along with [badges] for the live tab (the rows of the exam list); null for
  /// staff, on any other read and from an older server.
  final List<Map<String, dynamic>>? examsToday;

  /// Local ms when this was read.
  final int receivedAt;

  /// D8: the viewer's own student number in this course and its state (`claimed` / `confirmed` / `conflict`,
  /// as on the roster row), so a student can be told to ask the teacher when it is not confirmed. Read from
  /// `my_student_no` / `my_student_no_state`, which the server sends to students only; null for staff and for a
  /// student without a number (no banner).
  final String? myStudentNo;
  final String? myStudentNoState;
}

/// Counts on a course's tabs (`GET /courses/{cid}/badges`): announcements unread, assignments still to hand in
/// (students; null for staff) and discussion posts by others since Discussion was last opened. Exams are counted from the live
/// channel. [invitesExpiring] (staff) is the reminder on the Roster entry.
class CourseBadges {
  const CourseBadges({this.announcements, this.assignments, this.discussions = 0, this.invitesExpiring});

  /// Unread announcements (the announcements tab keeps its own count in step from here).
  final int? announcements;
  final int? assignments;
  final int discussions;

  /// Unclaimed invitations about to expire; null for students.
  final int? invitesExpiring;

  factory CourseBadges.fromJson(Map<String, dynamic> j) => CourseBadges(
    announcements: (j['announcements'] as num?)?.toInt(),
    assignments: (j['assignments'] as num?)?.toInt(),
    discussions: (j['discussions'] as num?)?.toInt() ?? 0,
    invitesExpiring: (j['invites_expiring'] as num?)?.toInt(),
  );

  CourseBadges copyWith({int? discussions, int? assignments}) => CourseBadges(
    announcements: announcements,
    assignments: assignments ?? this.assignments,
    discussions: discussions ?? this.discussions,
    invitesExpiring: invitesExpiring,
  );
}

/// Chapter folder (T-QST-01 grouping).
class Folder {
  const Folder({required this.id, required this.name, required this.sort});

  factory Folder.fromJson(Map<String, dynamic> j) =>
      Folder(id: j['id'] as String, name: j['name'] as String, sort: (j['sort'] as num?)?.toInt() ?? 0);

  final String id;
  final String name;
  final int sort;
}
