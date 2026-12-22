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
    this.unencodable = const [],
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
    unencodable: [for (final c in (j['params'] as Map?)?['unencodable'] as List<dynamic>? ?? const []) c as String],
  );

  /// Characters a Big5 file could not hold (they are `?` in it).
  final List<String> unencodable;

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

  /// Name to save under: the server's `<course>_<kind>_<time>.<ext>`, or a fallback.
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
    unencodable: unencodable,
  );
}

/// Kinds a course-level export can request here (activity_result is started from the activity, T-LIVE-12).
const exportKinds = ['grade_summary', 'weighted_grades', 'attendance'];
const exportFormats = ['csv', 'xlsx'];

/// Exports a school format can be applied to (SDD §22.43).
const layoutKinds = ['grade_summary', 'weighted_grades'];

class LayoutColumn {
  const LayoutColumn(this.key, {this.title, this.value});

  factory LayoutColumn.fromJson(Map<String, dynamic> j) =>
      LayoutColumn(j['key'] as String, title: j['title'] as String?, value: j['value'] as String?);

  /// A column of the export, or `text` (the same [value] on every row).
  final String key;

  /// The heading the school expects; null = the export's own.
  final String? title;
  final String? value;

  Map<String, Object> toJson() => {'key': key, 'title': ?title, 'value': ?value};
}

class ExportLayout {
  const ExportLayout({required this.columns, this.encoding = 'utf-8-bom', this.header = true});

  factory ExportLayout.fromJson(Map<String, dynamic> j) => ExportLayout(
    columns: [for (final c in j['columns'] as List<dynamic>) LayoutColumn.fromJson(Map<String, dynamic>.from(c as Map))],
    encoding: j['encoding'] as String? ?? 'utf-8-bom',
    header: j['header'] as bool? ?? true,
  );

  final List<LayoutColumn> columns;

  /// `utf-8-bom` | `utf-8` | `big5` (CSV only).
  final String encoding;
  final bool header;

  Map<String, Object> toJson() => {
    'columns': [for (final c in columns) c.toJson()],
    'encoding': encoding,
    'header': header,
  };
}

/// `GET /courses/{cid}/export-layouts/{kind}`.
class ExportLayoutOptions {
  const ExportLayoutOptions({required this.available, this.mine, this.course});

  factory ExportLayoutOptions.fromJson(Map<String, dynamic> j) {
    ExportLayout? layout(Object? l) => l is Map ? ExportLayout.fromJson(Map<String, dynamic>.from(l)) : null;
    return ExportLayoutOptions(
      available: [for (final c in j['available'] as List<dynamic>) (key: (c as Map)['key'] as String, title: c['title'] as String)],
      mine: layout(j['mine']),
      course: layout(j['course']),
    );
  }

  final List<({String key, String title})> available;
  final ExportLayout? mine;
  final ExportLayout? course;
}
