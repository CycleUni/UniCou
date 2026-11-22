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

/// Weekly meeting time (timetable, SDD §22.10): Asia/Taipei wall clock, weekday 0 = Sunday … 6 = Saturday.
class CourseMeeting {
  const CourseMeeting({required this.weekday, required this.startTime, required this.endTime, this.id = '', this.location});

  factory CourseMeeting.fromJson(Map<String, dynamic> j) => CourseMeeting(
    id: j['id'] as String? ?? '',
    weekday: (j['weekday'] as num).toInt(),
    startTime: j['start_time'] as String,
    endTime: j['end_time'] as String,
    location: j['location'] as String?,
  );

  final String id;
  final int weekday;

  /// `HH:MM`.
  final String startTime;
  final String endTime;
  final String? location;

  int get startMinute => minuteOfDay(startTime);
  int get endMinute => minuteOfDay(endTime);

  Map<String, dynamic> toJson() => {
    'weekday': weekday,
    'start_time': startTime,
    'end_time': endTime,
    'location': (location == null || location!.trim().isEmpty) ? null : location!.trim(),
  };
}

/// `HH:MM` → minutes since midnight.
int minuteOfDay(String hhmm) {
  final parts = hhmm.split(':');
  return int.parse(parts[0]) * 60 + int.parse(parts[1]);
}

/// Minutes since midnight → `HH:MM`.
String hhmmOf(int minute) => '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

List<CourseMeeting> meetingsFromJson(Object? raw) => [
  for (final m in (raw as List<dynamic>? ?? const [])) CourseMeeting.fromJson(Map<String, dynamic>.from(m as Map)),
];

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
  });

  factory CourseSummary.fromJson(Map<String, dynamic> j) => CourseSummary(
    id: j['id'] as String,
    title: j['title'] as String,
    semester: j['semester'] as String?,
    role: courseRoleFromWire(j['role'] as String?),
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    visibleToStudents: j['visible_to_students'] as bool? ?? true,
    meetings: meetingsFromJson(j['meetings']),
  );

  final String id;
  final String title;
  final String? semester;
  final CourseRole role;
  final int createdAt;

  /// T-CRS-06: false = hidden from students (they no longer get it in their list).
  final bool visibleToStudents;

  /// Sorted by (weekday, start time).
  final List<CourseMeeting> meetings;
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
  });

  factory CourseDetail.fromJson(Map<String, dynamic> j) => CourseDetail(
    id: j['id'] as String,
    title: j['title'] as String,
    semester: j['semester'] as String?,
    description: j['description'] as String?,
    role: courseRoleFromWire(j['role'] as String?),
    rev: (j['rev'] as num?)?.toInt() ?? 0,
    joinCode: j['join_code'] as String?,
    joinCodeEnabled: j['join_code_enabled'] as bool? ?? false,
    visibleToStudents: j['visible_to_students'] as bool? ?? true,
    studentHistoryEnabled: j['student_history_enabled'] as bool? ?? true,
    meetings: meetingsFromJson(j['meetings']),
  );

  final String id;
  final String title;
  final String? semester;
  final String? description;
  final CourseRole role;
  final int rev;
  final String? joinCode;
  final bool joinCodeEnabled;

  /// T-CRS-06.
  final bool visibleToStudents;

  /// T-CRS-08 (D-19): students may look back at their own answers and attendance.
  final bool studentHistoryEnabled;

  /// Weekly meeting times, sorted by (weekday, start time); every member sees them.
  final List<CourseMeeting> meetings;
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
