import 'auth_state.dart' show SchoolRef;

/// Where an account stands with teacher approval (`teacher_application.status` of `GET /me`, SDD §22.33):
/// `none` (never applied, withdrew, or was approved but is no longer a teacher), `pending`, `approved`, `rejected`.
enum TeacherApplicationStatus {
  none,
  pending,
  approved,
  rejected;

  static TeacherApplicationStatus fromWire(String? v) => values.firstWhere((s) => s.name == v, orElse: () => none);
}

/// One application as its applicant sees it (`TeacherApplication`, SDD §22.33).
class TeacherApplication {
  const TeacherApplication({
    required this.id,
    required this.school,
    required this.unitTitle,
    required this.note,
    required this.status,
    required this.rejectReason,
    required this.createdAt,
    required this.reviewedAt,
  });

  factory TeacherApplication.fromJson(Map<String, dynamic> j) => TeacherApplication(
    id: j['id'] as String,
    school: j['school'] is Map ? SchoolRef.fromJson(Map<String, dynamic>.from(j['school'] as Map)) : null,
    unitTitle: j['unit_title'] as String? ?? '',
    note: j['note'] as String?,
    status: j['status'] as String? ?? 'pending',
    rejectReason: j['reject_reason'] as String?,
    createdAt: DateTime.fromMillisecondsSinceEpoch((j['created_at'] as num?)?.toInt() ?? 0),
    reviewedAt: j['reviewed_at'] is num ? DateTime.fromMillisecondsSinceEpoch((j['reviewed_at'] as num).toInt()) : null,
  );

  final String id;

  /// The school named on the application (it decides who reviews it); null = not in the list (platform admins review).
  final SchoolRef? school;
  final String unitTitle;
  final String? note;

  /// pending | approved | rejected | withdrawn.
  final String status;

  /// Why it was turned down (status rejected).
  final String? rejectReason;
  final DateTime createdAt;

  /// When it was closed (approved, rejected, withdrawn or closed automatically).
  final DateTime? reviewedAt;
}

/// `teacher_application` of `GET /me` (and the answer of `/me/teacher-application`): the status and the latest
/// application, null when there never was one.
class TeacherApplicationState {
  const TeacherApplicationState({this.status = TeacherApplicationStatus.none, this.application});

  factory TeacherApplicationState.fromJson(Object? j) {
    if (j is! Map) return const TeacherApplicationState();
    final app = j['application'];
    return TeacherApplicationState(
      status: TeacherApplicationStatus.fromWire(j['status'] as String?),
      application: app is Map ? TeacherApplication.fromJson(Map<String, dynamic>.from(app)) : null,
    );
  }

  final TeacherApplicationStatus status;
  final TeacherApplication? application;

  bool get isPending => status == TeacherApplicationStatus.pending;
  bool get isRejected => status == TeacherApplicationStatus.rejected;
}
