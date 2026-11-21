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

/// `GET /courses` row (S-CRS-02).
class CourseSummary {
  const CourseSummary({required this.id, required this.title, required this.role, this.semester, this.createdAt = 0});

  factory CourseSummary.fromJson(Map<String, dynamic> j) => CourseSummary(
    id: j['id'] as String,
    title: j['title'] as String,
    semester: j['semester'] as String?,
    role: courseRoleFromWire(j['role'] as String?),
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String title;
  final String? semester;
  final CourseRole role;
  final int createdAt;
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
  );

  final String id;
  final String title;
  final String? semester;
  final String? description;
  final CourseRole role;
  final int rev;
  final String? joinCode;
  final bool joinCodeEnabled;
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
