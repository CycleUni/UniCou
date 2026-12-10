import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';

/// T-QST-14 question import (SDD §22.27): the file goes to the API as is; parsing and validation happen
/// there, so the preview and the commit run the same checks.

const xlsxMime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// One `.csv` / `.xlsx` the teacher picked.
class PickedSheet {
  const PickedSheet(this.name, this.bytes);
  final String name;
  final Uint8List bytes;

  bool get isXlsx => name.toLowerCase().endsWith('.xlsx');
  String get mime => isXlsx ? xlsxMime : 'text/csv; charset=utf-8';
}

/// Opens the platform picker for one .csv / .xlsx file; null when cancelled. Overridden in tests.
final questionFilePickerProvider = Provider<Future<PickedSheet?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['csv', 'xlsx']);
    if (files.isEmpty) return null;
    final f = files.first;
    return PickedSheet(f.name, await f.readAsBytes());
  },
);

class ImportRowError {
  const ImportRowError(this.field, this.message);
  final String field;

  /// Validation key (`qimport.validation.*`).
  final String message;
}

class ImportedOption {
  const ImportedOption(this.label, this.isCorrect, [this.misconception]);
  final String label;
  final bool isCorrect;
  final String? misconception;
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
  });

  factory ImportedQuestion.fromJson(Map<String, dynamic> j) => ImportedQuestion(
    row: (j['row'] as num?)?.toInt() ?? 0,
    type: j['type'] as String?,
    prompt: j['prompt'] as String? ?? '',
    options: [
      for (final o in (j['options'] as List<dynamic>? ?? const []))
        ImportedOption((o as Map)['label'] as String? ?? '', o['is_correct'] == true, o['misconception'] as String?),
    ],
    allowOther: j['allow_other'] == true,
    folder: j['folder'] as String?,
    tags: [for (final t in (j['tags'] as List<dynamic>? ?? const [])) '$t'],
    errors: [
      for (final e in (j['errors'] as List<dynamic>? ?? const []))
        ImportRowError((e as Map)['field'] as String? ?? '', e['message'] as String? ?? ''),
    ],
  );

  /// Row number in the file (the header is row 1 in the template).
  final int row;

  /// single / multi / text; null when the 題型 cell is not recognised.
  final String? type;
  final String prompt;
  final List<ImportedOption> options;
  final bool allowOther;
  final String? folder;
  final List<String> tags;
  final List<ImportRowError> errors;

  bool get isError => errors.isNotEmpty;
}

class QuestionImportPreview {
  const QuestionImportPreview({
    required this.total,
    required this.validCount,
    required this.errorCount,
    this.newFolders = const [],
    this.rows = const [],
  });

  factory QuestionImportPreview.fromJson(Map<String, dynamic> j) => QuestionImportPreview(
    total: (j['total'] as num?)?.toInt() ?? 0,
    validCount: (j['valid_count'] as num?)?.toInt() ?? 0,
    errorCount: (j['error_count'] as num?)?.toInt() ?? 0,
    newFolders: [for (final f in (j['new_folders'] as List<dynamic>? ?? const [])) '$f'],
    rows: [for (final r in (j['rows'] as List<dynamic>? ?? const [])) ImportedQuestion.fromJson(Map<String, dynamic>.from(r as Map))],
  );

  final int total;
  final int validCount;
  final int errorCount;

  /// Chapters the commit creates.
  final List<String> newFolders;
  final List<ImportedQuestion> rows;
}

class QuestionImportResult {
  const QuestionImportResult({required this.created, required this.foldersCreated, required this.status});
  final int created;
  final int foldersCreated;
  final String status;
}

class QuestionImportRepository {
  QuestionImportRepository(this._api);
  final ApiClient _api;

  /// The file goes as raw bytes (a Uint8List, not a stream): a request replayed after a token refresh sends it again.
  Options _fileOptions(PickedSheet f) => Options(contentType: f.mime);

  /// The template (`format` csv / xlsx, `lang` zh / en).
  Future<Uint8List> template(String cid, {String format = 'xlsx', String lang = 'zh'}) => apiCall(() async {
    final res = await _api.dio.get<List<int>>(
      '/courses/$cid/question-imports/template',
      queryParameters: {'format': format, 'lang': lang},
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(res.data ?? const []);
  });

  Future<QuestionImportPreview> preview(String cid, PickedSheet f) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/question-imports/preview',
      data: f.bytes,
      options: _fileOptions(f),
    );
    return QuestionImportPreview.fromJson(res.data!);
  });

  /// Writes every row (draft or ready); the API refuses the whole file if any row is invalid. [idempotencyKey]
  /// is made once per file and status: a resend (a tap again after a lost response) returns the first result
  /// instead of importing the questions twice.
  Future<QuestionImportResult> commit(String cid, PickedSheet f, {required String status, required String idempotencyKey}) =>
      apiCall(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
          '/courses/$cid/question-imports',
          queryParameters: {'status': status},
          data: f.bytes,
          options: Options(contentType: f.mime, extra: {idem.idempotencyKey: idempotencyKey}),
        );
        final d = res.data!;
        return QuestionImportResult(
          created: (d['created'] as num?)?.toInt() ?? 0,
          foldersCreated: (d['folders_created'] as num?)?.toInt() ?? 0,
          status: d['status'] as String? ?? status,
        );
      });
}

final questionImportRepositoryProvider = Provider<QuestionImportRepository>(
  (ref) => QuestionImportRepository(ref.watch(apiClientProvider)),
);
