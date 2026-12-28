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

/// One file of a submission.
class HwFile {
  const HwFile({required this.fileId, this.name, this.sizeBytes});

  factory HwFile.fromJson(Map<String, dynamic> j) =>
      HwFile(fileId: j['file_id'] as String, name: j['file_name'] as String?, sizeBytes: _intOrNull(j['size_bytes']));

  final String fileId;
  final String? name;
  final int? sizeBytes;
}

List<HwFile> _filesOf(Object? v) => v is List
    ? [
        for (final e in v)
          if (e is Map) HwFile.fromJson(Map<String, dynamic>.from(e)),
      ]
    : const [];

/// The links of a submission; none from an older server.
List<String> _linksOf(Object? v) => v is List ? [...v.whereType<String>()] : const [];

/// The most files and links together one submission may hold (the server's limit).
const maxSubmissionFiles = 10;

/// The student's own (last) submission (S-HW-01: only the latest is kept, as a set of up to [maxSubmissionFiles] files).
class MySubmission {
  const MySubmission({
    required this.fileId,
    this.files = const [],
    this.links = const [],
    this.submittedAt,
    this.version = 1,
    this.grade,
    this.feedbackFirst,
  });

  factory MySubmission.fromJson(Map<String, dynamic> j) => MySubmission(
    fileId: j['file_id'] as String,
    files: _filesOf(j['files']),
    links: _linksOf(j['links']),
    submittedAt: _intOrNull(j['submitted_at']),
    version: _intOrNull(j['version']) ?? 1,
    grade: j['grade'] is Map ? HwGrade.fromJson(Map<String, dynamic>.from(j['grade'] as Map)) : null,
    feedbackFirst: j['feedback_first'] is Map ? MyReveal.fromJson(Map<String, dynamic>.from(j['feedback_first'] as Map)) : null,
  );

  /// The first file; empty when only links were handed in.
  final String fileId;

  /// Every file, in order; empty from an older server, where [fileId] is the only one.
  final List<HwFile> files;

  /// The links handed in, in order (SDD §22.101).
  final List<String> links;
  final int? submittedAt;
  final int version;

  /// [files], or just the first file for an older server.
  List<HwFile> get allFiles => files.isEmpty ? [if (fileId.isNotEmpty) HwFile(fileId: fileId)] : files;

  /// Only once staff release the scores and graded this submission (T-HW-03, S-HW-02), or once Feedback first reveals it.
  final HwGrade? grade;

  /// Present only while the assignment has Feedback first on (SDD §22.61).
  final MyReveal? feedbackFirst;
}

/// Feedback first switched on for an assignment (SDD §22.61): the response deadline and whether a revised file is taken.
class RevealGate {
  const RevealGate({required this.until, this.allowRevision = false});

  factory RevealGate.fromJson(Map<String, dynamic> j) =>
      RevealGate(until: _intOrNull(j['until']) ?? 0, allowRevision: j['allow_revision'] == true);

  final int until;
  final bool allowRevision;
}

/// Where the student stands on a Feedback first assignment.
class MyReveal {
  const MyReveal({this.graded = false, this.opened = false, this.responded = false});

  factory MyReveal.fromJson(Map<String, dynamic> j) =>
      MyReveal(graded: j['graded'] == true, opened: j['opened'] == true, responded: j['responded'] == true);

  final bool graded;
  final bool opened;
  final bool responded;
}

/// The student's one response to the feedback.
class RevealResponse {
  const RevealResponse({required this.point, this.note = '', this.respondedAt, this.revisionFileId, this.revisionFileName, this.result});

  factory RevealResponse.fromJson(Map<String, dynamic> j) => RevealResponse(
    point: j['point'] as String? ?? '',
    note: j['note'] as String? ?? '',
    respondedAt: _intOrNull(j['responded_at']),
    revisionFileId: j['revision_file_id'] as String?,
    revisionFileName: j['revision_file_name'] as String?,
    result: j['result'] as String?,
  );

  final String point;
  final String note;
  final int? respondedAt;
  final String? revisionFileId;
  final String? revisionFileName;

  /// accepted / rejected by the teacher; null = not looked at yet.
  final String? result;
}

/// `PUT …/my-feedback/open|response`: the feedback, its lines to pick from, and the score once it may be seen.
class RevealView {
  const RevealView({
    required this.until,
    this.allowRevision = false,
    this.feedback = '',
    this.points = const [],
    this.maxScore,
    this.revealed = false,
    this.score,
    this.response,
  });

  factory RevealView.fromJson(Map<String, dynamic> j) => RevealView(
    until: _intOrNull(j['until']) ?? 0,
    allowRevision: j['allow_revision'] == true,
    feedback: j['feedback'] as String? ?? '',
    points: [for (final p in j['points'] as List<dynamic>? ?? const []) p as String],
    maxScore: _numOrNull(j['max_score']),
    revealed: j['revealed'] == true,
    score: _numOrNull(j['score']),
    response: j['response'] is Map ? RevealResponse.fromJson(Map<String, dynamic>.from(j['response'] as Map)) : null,
  );

  final int until;
  final bool allowRevision;
  final String feedback;
  final List<String> points;
  final double? maxScore;
  final bool revealed;

  /// Only when [revealed].
  final double? score;
  final RevealResponse? response;
}

/// One student of the teacher's Feedback first list.
class RevealRow {
  const RevealRow({
    required this.userId,
    required this.displayName,
    this.studentNo,
    this.seatNo,
    this.state = 'not_opened',
    this.point,
    this.note = '',
    this.revisionFileId,
    this.revisionFileName,
    this.result,
  });

  factory RevealRow.fromJson(Map<String, dynamic> j) => RevealRow(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: _intOrNull(j['seat_no']),
    state: j['state'] as String? ?? 'not_opened',
    point: j['point'] as String?,
    note: j['note'] as String? ?? '',
    revisionFileId: j['revision_file_id'] as String?,
    revisionFileName: j['revision_file_name'] as String?,
    result: j['result'] as String?,
  );

  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;

  /// not_opened / opened / responded.
  final String state;
  final String? point;
  final String note;
  final String? revisionFileId;
  final String? revisionFileName;
  final String? result;
}

/// `GET /assignments/{hid}/feedback-first` (staff).
class RevealOverview {
  const RevealOverview({
    this.enabled = false,
    this.until,
    this.allowRevision = false,
    this.scoresReleased = false,
    this.ungraded = 0,
    this.students = 0,
    this.notOpened = 0,
    this.opened = 0,
    this.responded = 0,
    this.toReview = 0,
    this.results = const [],
  });

  factory RevealOverview.fromJson(Map<String, dynamic> j) {
    final c = j['counts'] is Map ? Map<String, dynamic>.from(j['counts'] as Map) : const <String, dynamic>{};
    return RevealOverview(
      enabled: j['enabled'] == true,
      until: _intOrNull(j['until']),
      allowRevision: j['allow_revision'] == true,
      scoresReleased: j['scores_released'] == true,
      ungraded: _intOrNull(j['ungraded']) ?? 0,
      students: _intOrNull(c['students']) ?? 0,
      notOpened: _intOrNull(c['not_opened']) ?? 0,
      opened: _intOrNull(c['opened']) ?? 0,
      responded: _intOrNull(c['responded']) ?? 0,
      toReview: _intOrNull(c['to_review']) ?? 0,
      results: [for (final r in j['results'] as List<dynamic>? ?? const []) RevealRow.fromJson(Map<String, dynamic>.from(r as Map))],
    );
  }

  final bool enabled;
  final int? until;
  final bool allowRevision;
  final bool scoresReleased;

  /// Handed in but without a score or written feedback: switching on waits for these.
  final int ungraded;
  final int students;
  final int notOpened;
  final int opened;
  final int responded;
  final int toReview;
  final List<RevealRow> results;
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
    this.feedbackFirst,
    this.filesExpireAt,
    this.filesExpired = false,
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
    feedbackFirst: j['feedback_first'] is Map ? RevealGate.fromJson(Map<String, dynamic>.from(j['feedback_first'] as Map)) : null,
    filesExpireAt: _intOrNull(j['files_expire_at']),
    filesExpired: j['files_expired'] == true,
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

  /// Feedback first (SDD §22.61) is on: graded students read the feedback before the score.
  final RevealGate? feedbackFirst;

  /// Epoch ms when the submitted files are removed (a year after the deadline unless staff kept them longer); null = unknown (older server).
  final int? filesExpireAt;

  /// The submitted files were already removed; grades and feedback stay.
  final bool filesExpired;

  bool get scored => maxScore != null;

  /// Optimistic flip of the instant-effect fields (publish / close / release scores); the server
  /// copy then replaces this row, a failure restores the previous one.
  Assignment copyWith({String? status, String? storedStatus, bool? scoresReleased, int? rev}) => Assignment(
    id: id,
    courseId: courseId,
    title: title,
    body: body,
    dueAt: dueAt,
    status: status ?? this.status,
    attachments: attachments,
    createdAt: createdAt,
    rev: rev ?? this.rev,
    storedStatus: storedStatus ?? this.storedStatus,
    mySubmission: mySubmission,
    maxScore: maxScore,
    scoresReleased: scoresReleased ?? this.scoresReleased,
    feedbackFirst: feedbackFirst,
    filesExpireAt: filesExpireAt,
    filesExpired: filesExpired,
  );

  /// A row pushed over the socket ([this]) with what is the viewer's own kept from [cur], the row they already have: the pushed
  /// row has no submission, reveal state or file-retention data (they differ per viewer or are read separately).
  Assignment withViewerOf(Assignment cur) => Assignment(
    id: id,
    courseId: courseId,
    title: title,
    body: body,
    dueAt: dueAt,
    status: status,
    attachments: attachments,
    createdAt: createdAt,
    rev: rev,
    storedStatus: storedStatus,
    mySubmission: cur.mySubmission,
    maxScore: maxScore,
    scoresReleased: scoresReleased,
    feedbackFirst: cur.feedbackFirst,
    filesExpireAt: cur.filesExpireAt,
    filesExpired: cur.filesExpired,
  );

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
    this.files = const [],
    this.links = const [],
    this.submittedAt,
    this.version,
    this.score,
    this.feedback = '',
    this.gradedAt,
    this.filesStale = false,
  });

  factory SubmissionRow.fromJson(Map<String, dynamic> j) => SubmissionRow(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: _intOrNull(j['seat_no']),
    submitted: j['submitted'] == true,
    // An empty text: links only.
    fileId: j['file_id'] == '' ? null : j['file_id'] as String?,
    fileName: j['file_name'] as String?,
    sizeBytes: _intOrNull(j['size_bytes']),
    files: _filesOf(j['files']),
    links: _linksOf(j['links']),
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
  final List<HwFile> files;
  final List<String> links;

  /// [files], or just the first file for an older server.
  List<HwFile> get allFiles =>
      files.isNotEmpty ? files : [if (fileId != null) HwFile(fileId: fileId!, name: fileName, sizeBytes: sizeBytes)];
  final int? submittedAt;
  final int? version;

  /// T-HW-03 grade (staff see it before release).
  final double? score;
  final String feedback;
  final int? gradedAt;

  bool get graded => gradedAt != null;

  /// Graded as the staff list counts it: a scored assignment needs a score (feedback alone leaves it
  /// "Not graded", and it counts as 0 once released); an unscored one any grade.
  bool gradedFor(double? maxScore) => maxScore != null ? score != null : graded;

  /// Handed in again after it was graded: the grade may need another look.
  bool get resubmittedAfterGrade => gradedAt != null && submittedAt != null && submittedAt! > gradedAt!;

  /// A hand-in pushed over the socket: the files in this row are from the version before (the push carries no file names), so
  /// [filesStale] is set and the row offers a reload instead of a download. The grade, if any, stays.
  final bool filesStale;

  SubmissionRow copyWith({
    bool? submitted,
    int? submittedAt,
    int? version,
    double? score,
    String? feedback,
    int? gradedAt,
    bool clearGrade = false,
    bool? filesStale,
  }) => SubmissionRow(
    userId: userId,
    displayName: displayName,
    studentNo: studentNo,
    seatNo: seatNo,
    submitted: submitted ?? this.submitted,
    fileId: fileId,
    fileName: fileName,
    sizeBytes: sizeBytes,
    files: files,
    links: links,
    submittedAt: submittedAt ?? this.submittedAt,
    version: version ?? this.version,
    score: clearGrade ? score : (score ?? this.score),
    feedback: clearGrade ? (feedback ?? '') : (feedback ?? this.feedback),
    gradedAt: clearGrade ? gradedAt : (gradedAt ?? this.gradedAt),
    filesStale: filesStale ?? this.filesStale,
  );

  /// [gradedAt] null: the grade was cleared (neither a score nor feedback).
  SubmissionRow withGrade({required double? score, required String feedback, required int? gradedAt}) =>
      copyWith(score: score, feedback: feedback, gradedAt: gradedAt, clearGrade: true);
}
