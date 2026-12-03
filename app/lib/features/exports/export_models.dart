/// Export job (`export_jobs`, SDD §15): queued → running → done (7-day expiry) | failed; done → expired.
class ExportJob {
  const ExportJob({
    required this.id,
    required this.kind,
    required this.format,
    required this.status,
    required this.createdAt,
    this.fileName,
    this.rowCount,
    this.errorCode,
    this.finishedAt,
    this.expiresAt,
  });

  factory ExportJob.fromJson(Map<String, dynamic> j) => ExportJob(
    id: j['id'] as String,
    kind: j['kind'] as String? ?? '',
    format: j['format'] as String? ?? 'csv',
    status: j['status'] as String? ?? 'queued',
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    fileName: j['file_name'] as String?,
    rowCount: (j['row_count'] as num?)?.toInt(),
    errorCode: j['error_code'] as String?,
    finishedAt: (j['finished_at'] as num?)?.toInt(),
    expiresAt: (j['expires_at'] as num?)?.toInt(),
  );

  final String id;

  /// `attendance` | `grade_summary` | `weighted_grades` | `activity_result` | `exam_scores`.
  final String kind;

  /// `csv` | `xlsx`.
  final String format;
  final String status;
  final int createdAt;
  final String? fileName;
  final int? rowCount;
  final String? errorCode;
  final int? finishedAt;
  final int? expiresAt;

  bool get isPending => status == 'queued' || status == 'running';

  /// Past `expires_at` counts as expired before the cleanup cron flips the status.
  bool isExpired(int nowMs) => status == 'expired' || (status == 'done' && expiresAt != null && expiresAt! <= nowMs);

  bool canDownload(int nowMs) => status == 'done' && !isExpired(nowMs);

  String get mimeType => format == 'xlsx' ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' : 'text/csv';

  /// Name to save under: the server's `<課程名>_<類型>_<時間>.<ext>`, or a fallback.
  String get saveName => fileName ?? 'export-$id.$format';

  ExportJob withStatus(String s) => ExportJob(
    id: id,
    kind: kind,
    format: format,
    status: s,
    createdAt: createdAt,
    fileName: fileName,
    rowCount: rowCount,
    errorCode: errorCode,
    finishedAt: finishedAt,
    expiresAt: expiresAt,
  );
}

/// Kinds a course-level export can request here (activity_result is started from the activity, T-LIVE-12).
const exportKinds = ['grade_summary', 'weighted_grades', 'attendance'];
const exportFormats = ['csv', 'xlsx'];
