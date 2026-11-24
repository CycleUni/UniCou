int? _intOrNull(Object? v) => v is num ? v.toInt() : null;

/// A brief attachment (`assignment_brief` file).
class HwAttachment {
  const HwAttachment({required this.fileId, this.name, this.contentType});

  factory HwAttachment.fromJson(Map<String, dynamic> j) =>
      HwAttachment(fileId: j['file_id'] as String, name: j['name'] as String?, contentType: j['content_type'] as String?);

  final String fileId;
  final String? name;
  final String? contentType;

  String get displayName => name ?? fileId;
}

/// The student's own (last) submission (S-HW-01: only the latest is kept).
class MySubmission {
  const MySubmission({required this.fileId, this.submittedAt, this.version = 1});

  factory MySubmission.fromJson(Map<String, dynamic> j) =>
      MySubmission(fileId: j['file_id'] as String, submittedAt: _intOrNull(j['submitted_at']), version: _intOrNull(j['version']) ?? 1);

  final String fileId;
  final int? submittedAt;
  final int version;
}

/// `assignments` row as the API returns it (T-HW-01; SDD §11.3). [status] is the effective one: a
/// published assignment past `due_at` is `closed`.
class Assignment {
  const Assignment({
    required this.id,
    required this.courseId,
    required this.title,
    this.body = '',
    this.dueAt,
    this.status = 'draft',
    this.attachments = const [],
    this.createdAt = 0,
    this.rev,
    this.storedStatus,
    this.mySubmission,
  });

  factory Assignment.fromJson(Map<String, dynamic> j) => Assignment(
    id: j['id'] as String,
    courseId: j['course_id'] as String? ?? '',
    title: j['title'] as String? ?? '',
    body: j['body'] as String? ?? '',
    dueAt: _intOrNull(j['due_at']),
    status: j['status'] as String? ?? 'draft',
    attachments: [
      for (final a in j['attachments'] as List<dynamic>? ?? const []) HwAttachment.fromJson(Map<String, dynamic>.from(a as Map)),
    ],
    createdAt: _intOrNull(j['created_at']) ?? 0,
    rev: _intOrNull(j['rev']),
    storedStatus: j['stored_status'] as String?,
    mySubmission: j['my_submission'] is Map ? MySubmission.fromJson(Map<String, dynamic>.from(j['my_submission'] as Map)) : null,
  );

  final String id;
  final String courseId;
  final String title;
  final String body;

  /// Epoch ms; null = no deadline.
  final int? dueAt;

  /// draft / published / closed (effective).
  final String status;
  final List<HwAttachment> attachments;
  final int createdAt;

  /// Staff only.
  final int? rev;

  /// Staff only: what the teacher set (a past-due `published` reads `closed` in [status]).
  final String? storedStatus;

  /// Students only.
  final MySubmission? mySubmission;

  /// D-15: no uploads once closed — by the server's status, or by the deadline passing while the page is open.
  bool acceptsSubmissions(DateTime now) => status == 'published' && (dueAt == null || dueAt! > now.millisecondsSinceEpoch);
}

/// What the editor sends.
class AssignmentDraft {
  const AssignmentDraft({required this.title, required this.body, required this.dueAt, required this.attachmentIds});
  final String title;
  final String body;
  final int? dueAt;
  final List<String> attachmentIds;
}

/// One student row of `GET /assignments/{hid}/submissions` (whole active roster, submitted or not).
class SubmissionRow {
  const SubmissionRow({
    required this.userId,
    required this.displayName,
    this.studentNo,
    this.seatNo,
    this.submitted = false,
    this.fileId,
    this.fileName,
    this.sizeBytes,
    this.submittedAt,
    this.version,
  });

  factory SubmissionRow.fromJson(Map<String, dynamic> j) => SubmissionRow(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: _intOrNull(j['seat_no']),
    submitted: j['submitted'] == true,
    fileId: j['file_id'] as String?,
    fileName: j['file_name'] as String?,
    sizeBytes: _intOrNull(j['size_bytes']),
    submittedAt: _intOrNull(j['submitted_at']),
    version: _intOrNull(j['version']),
  );

  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;
  final bool submitted;
  final String? fileId;
  final String? fileName;
  final int? sizeBytes;
  final int? submittedAt;
  final int? version;
}
