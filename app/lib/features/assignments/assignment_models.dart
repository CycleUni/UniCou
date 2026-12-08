int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
double? _numOrNull(Object? v) => v is num ? v.toDouble() : null;

/// The student's released grade (S-HW-02): [score] is null when the assignment has no full marks
/// (feedback only) or the submission was not scored.
class HwGrade {
  const HwGrade({this.score, this.feedback = '', this.gradedAt});

  factory HwGrade.fromJson(Map<String, dynamic> j) =>
      HwGrade(score: _numOrNull(j['score']), feedback: j['feedback'] as String? ?? '', gradedAt: _intOrNull(j['graded_at']));

  final double? score;
  final String feedback;
  final int? gradedAt;
}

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
  const MySubmission({required this.fileId, this.submittedAt, this.version = 1, this.grade});

  factory MySubmission.fromJson(Map<String, dynamic> j) => MySubmission(
    fileId: j['file_id'] as String,
    submittedAt: _intOrNull(j['submitted_at']),
    version: _intOrNull(j['version']) ?? 1,
    grade: j['grade'] is Map ? HwGrade.fromJson(Map<String, dynamic>.from(j['grade'] as Map)) : null,
  );

  final String fileId;
  final int? submittedAt;
  final int version;

  /// Only once staff release the scores and graded this submission (T-HW-03, S-HW-02).
  final HwGrade? grade;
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
    this.maxScore,
    this.scoresReleased = false,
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
    maxScore: _numOrNull(j['max_score']),
    scoresReleased: j['scores_released'] == true,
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

  /// Full marks (T-HW-03); null = submission only, no score.
  final double? maxScore;

  /// Students see their score and feedback only once this is on (S-HW-02).
  final bool scoresReleased;

  bool get scored => maxScore != null;

  /// D-15: no uploads once closed — by the server's status, or by the deadline passing while the page is open.
  bool acceptsSubmissions(DateTime now) => status == 'published' && (dueAt == null || dueAt! > now.millisecondsSinceEpoch);
}

/// What the editor sends.
class AssignmentDraft {
  const AssignmentDraft({required this.title, required this.body, required this.dueAt, required this.attachmentIds, this.maxScore});
  final String title;
  final String body;
  final int? dueAt;
  final List<String> attachmentIds;

  /// Full marks; null = not graded.
  final double? maxScore;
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
    this.score,
    this.feedback = '',
    this.gradedAt,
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
    score: _numOrNull(j['score']),
    feedback: j['feedback'] as String? ?? '',
    gradedAt: _intOrNull(j['graded_at']),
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

  /// T-HW-03 grade (staff see it before release).
  final double? score;
  final String feedback;
  final int? gradedAt;

  bool get graded => gradedAt != null;

  /// Graded as the staff list counts it: a scored assignment needs a score (feedback alone leaves it
  /// 「未評分」, and it counts as 0 once released); an unscored one any grade.
  bool gradedFor(double? maxScore) => maxScore != null ? score != null : graded;

  /// Handed in again after it was graded: the grade may need another look.
  bool get resubmittedAfterGrade => gradedAt != null && submittedAt != null && submittedAt! > gradedAt!;

  /// [gradedAt] null: the grade was cleared (neither a score nor feedback).
  SubmissionRow withGrade({required double? score, required String feedback, required int? gradedAt}) => SubmissionRow(
    userId: userId,
    displayName: displayName,
    studentNo: studentNo,
    seatNo: seatNo,
    submitted: submitted,
    fileId: fileId,
    fileName: fileName,
    sizeBytes: sizeBytes,
    submittedAt: submittedAt,
    version: version,
    score: score,
    feedback: feedback,
    gradedAt: gradedAt,
  );
}
