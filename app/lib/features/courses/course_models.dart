import '../periods/period_models.dart';

export '../periods/period_models.dart' show hhmmOf, minuteOfDay;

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
  );

  final String id;
  final String title;
  final String? semester;
  final CourseRole role;
  final int createdAt;

  /// SDD §22.62: when the course's term begins and ends (ms); null = its semester names no term.
  final int? startsAt;
  final int? endsAt;

  /// SDD §22.62: the term calendar its semester is written in (tw, us, …); null = none.
  final String? region;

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
  });

  factory CourseDetail.fromJson(Map<String, dynamic> j) => CourseDetail(
    id: j['id'] as String,
    title: j['title'] as String,
    semester: j['semester'] as String?,
    region: j['region'] as String?,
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
  );

  final String id;
  final String title;
  final String? semester;

  /// SDD §22.62: the term calendar its semester is written in; null = none.
  final String? region;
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
