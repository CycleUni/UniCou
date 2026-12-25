import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';
import 'store_zip.dart';

/// T-QST-14 question import (SDD §22.27): the file goes to the API as is; parsing and validation happen
/// there, so the preview and the commit run the same checks. QTI packages (SDD §22.56) take the same way.

const xlsxMime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// One `.csv` / `.xlsx`, a QTI `.zip` / `.xml`, or a bundle of spreadsheets, the teacher picked.
class PickedSheet {
  const PickedSheet(this.name, this.bytes) : fileCount = 1, _zip = false;

  const PickedSheet._bundle(this.bytes, this.fileCount) : name = '', _zip = true;
  final String name;
  final Uint8List bytes;
  final int fileCount;
  final bool _zip;

  String get mime => switch (name.toLowerCase().split('.').last) {
    _ when _zip => 'application/zip',
    'xlsx' => xlsxMime,
    // The content type is how the API tells a QTI package from a spreadsheet.
    'zip' => 'application/zip',
    'xml' => 'application/xml',
    _ => 'text/csv; charset=utf-8',
  };

  /// Packs multiple spreadsheets into a deterministic zip bundle, deduplicating names case-insensitively.
  static PickedSheet bundle(List<PickedSheet> files) {
    final seen = <String>{};
    final entries = <({String name, Uint8List bytes})>[];
    for (final f in files) {
      var name = f.name;
      if (seen.contains(name.toLowerCase())) {
        final dot = name.lastIndexOf('.');
        final stem = dot > 0 ? name.substring(0, dot) : name;
        final ext = dot > 0 ? name.substring(dot) : '';
        var n = 2;
        do {
          name = '$stem ($n)$ext';
          n++;
        } while (seen.contains(name.toLowerCase()));
      }
      seen.add(name.toLowerCase());
      entries.add((name: name, bytes: f.bytes));
    }
    return PickedSheet._bundle(storeZip(entries), files.length);
  }
}

const questionFileExtensions = {'csv', 'xlsx', 'zip', 'xml'};

/// Opens the platform picker for one or more question files; empty list when canceled. Overridden in tests.
final questionFilePickerProvider = Provider<Future<List<PickedSheet>> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: questionFileExtensions.toList());
    return [for (final f in files) PickedSheet(f.name, await f.readAsBytes())];
  },
);

class ImportRowError {
  const ImportRowError(this.field, this.message, [this.detail]);
  final String field;

  /// Validation key (`qimport.validation.*`).
  final String message;
  final String? detail;
}

/// A code and its detail: what a QTI question loses when imported, or what the import check found.
class ImportNote {
  const ImportNote(this.code, [this.detail]);
  final String code;
  final String? detail;
}

class ImportedOption {
  const ImportedOption(this.label, this.isCorrect, [this.misconception, this.hasImage = false]);
  final String label;
  final bool isCorrect;
  final String? misconception;
  final bool hasImage;
}

/// One row of the preview.
class ImportedQuestion {
  const ImportedQuestion({
    required this.row,
    required this.type,
    required this.prompt,
    this.options = const [],
    this.allowOther = false,
    this.folder,
    this.tags = const [],
    this.errors = const [],
    this.hasImage = false,
    this.warnings = const [],
    this.checks = const [],
    this.source,
    this.sourceRow,
  });

  factory ImportedQuestion.fromJson(Map<String, dynamic> j) => ImportedQuestion(
    row: (j['row'] as num?)?.toInt() ?? 0,
    type: j['type'] as String?,
    prompt: j['prompt'] as String? ?? '',
    options: [
      for (final o in (j['options'] as List<dynamic>? ?? const []))
        ImportedOption(
          (o as Map)['label'] as String? ?? '',
          o['is_correct'] == true,
          o['misconception'] as String?,
          o['has_image'] == true,
        ),
    ],
    allowOther: j['allow_other'] == true,
    folder: j['folder'] as String?,
    tags: [for (final t in (j['tags'] as List<dynamic>? ?? const [])) '$t'],
    errors: [
      for (final e in (j['errors'] as List<dynamic>? ?? const []))
        ImportRowError((e as Map)['field'] as String? ?? '', e['message'] as String? ?? '', e['detail'] as String?),
    ],
    hasImage: j['has_image'] == true,
    warnings: _notes(j['warnings']),
    checks: _notes(j['checks']),
    source: j['source'] as String?,
    sourceRow: (j['source_row'] as num?)?.toInt(),
  );

  /// Row number in the file (the header is row 1 in the template).
  final int row;

  /// single / multi / text; null when the question-type cell is not recognized.
  final String? type;
  final String prompt;
  final List<ImportedOption> options;
  final bool allowOther;
  final String? folder;
  final List<String> tags;
  final List<ImportRowError> errors;

  /// The question has a picture (QTI).
  final bool hasImage;
  final List<ImportNote> warnings;

  /// SDD §22.56.3: duplicates, answer contradictions and paste leftovers worth a look. Never blocks.
  final List<ImportNote> checks;

  /// QTI / bundle: the item's file in the package.
  final String? source;

  /// Bundle: original row number in [source] when that file produced more than one question.
  final int? sourceRow;

  static List<ImportNote> _notes(Object? list) => [
    for (final n in (list as List<dynamic>? ?? const [])) ImportNote((n as Map)['code'] as String? ?? '', n['detail'] as String?),
  ];

  bool get isError => errors.isNotEmpty;
}

class QuestionImportPreview {
  const QuestionImportPreview({
    required this.total,
    required this.validCount,
    required this.errorCount,
    this.newFolders = const [],
    this.rows = const [],
    this.isQti = false,
    this.isBundle = false,
  });

  factory QuestionImportPreview.fromJson(Map<String, dynamic> j) => QuestionImportPreview(
    total: (j['total'] as num?)?.toInt() ?? 0,
    validCount: (j['valid_count'] as num?)?.toInt() ?? 0,
    errorCount: (j['error_count'] as num?)?.toInt() ?? 0,
    newFolders: [for (final f in (j['new_folders'] as List<dynamic>? ?? const [])) '$f'],
    rows: [for (final r in (j['rows'] as List<dynamic>? ?? const [])) ImportedQuestion.fromJson(Map<String, dynamic>.from(r as Map))],
    isQti: j['format'] == 'qti',
    isBundle: j['format'] == 'bundle',
  );

  final int total;
  final int validCount;
  final int errorCount;

  /// Chapters the commit creates.
  final List<String> newFolders;
  final List<ImportedQuestion> rows;

  /// A QTI package: the items that cannot be imported may be skipped.
  final bool isQti;

  /// A bundle of spreadsheets: rows/files that cannot be imported may be skipped.
  final bool isBundle;

  bool get canSkip => isQti || isBundle;
}

class QuestionImportResult {
  const QuestionImportResult({required this.created, required this.foldersCreated, required this.status, this.skipped = 0});
  final int skipped;
  final int created;
  final int foldersCreated;
  final String status;
}

class QuestionImportRepository {
  QuestionImportRepository(this._api);
  final ApiClient _api;

  /// The file goes as raw bytes (a Uint8List, not a stream): a request replayed after a token refresh sends it again.
  Options _fileOptions(PickedSheet f) => Options(contentType: f.mime);

  /// A course's bank, or ([cid] null) the person's own question sets (SDD §22.72): the same template and preview.
  static String _base(String? cid) => cid == null ? '/me/question-sets' : '/courses/$cid/question-imports';

  /// The template (`format` csv / xlsx, `lang` zh / en): the site's static file first (no Worker run); the API route
  /// answers the same bytes where the static file is not served (an older deploy, a dev server without assets).
  Future<Uint8List> template(String? cid, {String format = 'xlsx', String lang = 'zh'}) => apiCall(() async {
    final name = lang == 'en' ? 'question-import-template-en.$format' : 'question-import-template.$format';
    final origin = _api.dio.options.baseUrl.replaceFirst(RegExp(r'/api/v1/?$'), '');
    try {
      // The API client's transport without its headers.
      final plain = Dio()..httpClientAdapter = _api.dio.httpClientAdapter;
      final res = await plain.get<List<int>>('$origin/templates/$name', options: Options(responseType: ResponseType.bytes));
      final bytes = res.data;
      // A single-page-app fallback answers 200 with index.html for a missing file: only the real file is used.
      if (bytes != null && bytes.isNotEmpty && _looksLikeTemplate(bytes, format)) return Uint8List.fromList(bytes);
    } on DioException {
      // Fall through to the API route.
    }
    final res = await _api.dio.get<List<int>>(
      '${_base(cid)}/template',
      queryParameters: {'format': format, 'lang': lang},
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(res.data ?? const []);
  });

  /// xlsx is a zip (`PK`); csv must not be an HTML page.
  static bool _looksLikeTemplate(List<int> b, String format) =>
      format == 'xlsx' ? b.length > 2 && b[0] == 0x50 && b[1] == 0x4b : !(b.isNotEmpty && b[0] == 0x3c);

  Future<QuestionImportPreview> preview(String? cid, PickedSheet f) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('${_base(cid)}/preview', data: f.bytes, options: _fileOptions(f));
    return QuestionImportPreview.fromJson(res.data!);
  });

  /// Writes every row (draft or ready); the API refuses the whole file if any row is invalid. [idempotencyKey]
  /// is made once per file and status: a resend (a tap again after a lost response) returns the first result
  /// instead of importing the questions twice.
  Future<QuestionImportResult> commit(
    String cid,
    PickedSheet f, {
    required String status,
    required String idempotencyKey,
    bool skipInvalid = false,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/question-imports',
      queryParameters: {'status': status, if (skipInvalid) 'skip_invalid': '1'},
      data: f.bytes,
      options: Options(contentType: f.mime, extra: {idem.idempotencyKey: idempotencyKey}),
    );
    final d = res.data!;
    return QuestionImportResult(
      created: (d['created'] as num?)?.toInt() ?? 0,
      foldersCreated: (d['folders_created'] as num?)?.toInt() ?? 0,
      status: d['status'] as String? ?? status,
      skipped: (d['skipped'] as num?)?.toInt() ?? 0,
    );
  });

  /// The question bank (or one chapter) as a QTI 3.0 package, with how many questions it holds and how many its
  /// types left out (listed inside the zip).
  Future<({Uint8List bytes, int exported, int skipped})> exportQti(String cid, {String? folderId}) => apiCall(() async {
    final res = await _api.dio.get<List<int>>(
      '/courses/$cid/question-exports/qti',
      queryParameters: {'folder_id': ?folderId},
      options: Options(responseType: ResponseType.bytes),
    );
    int count(String header) => int.tryParse(res.headers.value(header) ?? '') ?? 0;
    return (bytes: Uint8List.fromList(res.data ?? const []), exported: count('x-unicou-exported'), skipped: count('x-unicou-skipped'));
  });
}

final questionImportRepositoryProvider = Provider<QuestionImportRepository>(
  (ref) => QuestionImportRepository(ref.watch(apiClientProvider)),
);
