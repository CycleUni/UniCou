import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../l10n/gen/app_localizations.dart';

/// Filling the school gradebook (SDD §22.43): the server stores nothing, so every call carries the file.

class PickedGradebook {
  const PickedGradebook(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// Opens the platform picker for one .xlsx file; null when canceled. Overridden in tests.
final gradebookPickerProvider = Provider<Future<PickedGradebook?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['xlsx']);
    if (files.isEmpty) return null;
    final f = files.first;
    return PickedGradebook(f.name, await f.readAsBytes());
  },
);

/// What the server read from the file, for choosing the columns.
class GradebookLook {
  const GradebookLook({
    required this.sheets,
    required this.sheet,
    required this.columns,
    required this.rows,
    required this.headerRow,
    this.idColumn,
  });

  factory GradebookLook.fromJson(Map<String, dynamic> j) => GradebookLook(
    sheets: [for (final s in j['sheets'] as List<dynamic>) s as String],
    sheet: j['sheet'] as String,
    columns: [for (final c in j['columns'] as List<dynamic>) c as String],
    rows: [
      for (final r in j['rows'] as List<dynamic>) [for (final c in r as List<dynamic>) c as String],
    ],
    headerRow: (j['header_row'] as num).toInt(),
    idColumn: j['id_column'] as String?,
  );

  final List<String> sheets;
  final String sheet;
  final List<String> columns;

  /// The first rows of the sheet.
  final List<List<String>> rows;
  final int headerRow;
  final String? idColumn;

  /// `C (regular grade)`: the column letter with its heading in row [header].
  String columnLabel(AppLocalizations l10n, String column, int header) {
    final i = columns.indexOf(column);
    final row = header >= 1 && header <= rows.length ? rows[header - 1] : const <String>[];
    final title = i >= 0 && i < row.length ? row[i].trim() : '';
    return title.isEmpty ? column : l10n.labelWithNote(column, title);
  }
}

/// A score a column can be filled with.
class GradeSource {
  const GradeSource({required this.key, required this.kind, required this.title});

  factory GradeSource.fromJson(Map<String, dynamic> j) =>
      GradeSource(key: j['key'] as String, kind: j['kind'] as String, title: j['title'] as String? ?? '');

  final String key;

  /// `total` | `component` | `exam` | `homework`.
  final String kind;
  final String title;
}

class GradebookIssue {
  const GradebookIssue({required this.type, this.row, this.column, this.studentNo, this.name, this.items = const [], this.value});

  factory GradebookIssue.fromJson(Map<String, dynamic> j) => GradebookIssue(
    type: j['type'] as String,
    row: (j['row'] as num?)?.toInt(),
    column: j['column'] as String?,
    studentNo: j['student_no'] as String?,
    name: j['name'] as String?,
    items: [for (final i in j['items'] as List<dynamic>? ?? const []) i as String],
    value: j['value'] as num?,
  );

  final String type;
  final int? row;
  final String? column;
  final String? studentNo;
  final String? name;
  final List<String> items;
  final num? value;
}

class GradebookChange {
  const GradebookChange({
    required this.row,
    required this.column,
    required this.studentNo,
    required this.name,
    required this.before,
    required this.after,
  });

  factory GradebookChange.fromJson(Map<String, dynamic> j) => GradebookChange(
    row: (j['row'] as num).toInt(),
    column: j['column'] as String,
    studentNo: j['student_no'] as String? ?? '',
    name: j['name'] as String? ?? '',
    before: j['before'] as String? ?? '',
    after: j['after'] as num,
  );

  final int row;
  final String column;
  final String studentNo;
  final String name;
  final String before;
  final num after;
}

class GradebookReport {
  const GradebookReport({required this.digest, required this.studentsInFile, this.issues = const [], this.changes = const []});

  factory GradebookReport.fromJson(Map<String, dynamic> j) => GradebookReport(
    digest: j['digest'] as String,
    studentsInFile: (j['students_in_file'] as num?)?.toInt() ?? 0,
    issues: [for (final i in j['issues'] as List<dynamic>) GradebookIssue.fromJson(Map<String, dynamic>.from(i as Map))],
    changes: [for (final c in j['changes'] as List<dynamic>) GradebookChange.fromJson(Map<String, dynamic>.from(c as Map))],
  );

  /// Sent back with the download: the server refuses if the report is out of date.
  final String digest;
  final int studentsInFile;
  final List<GradebookIssue> issues;
  final List<GradebookChange> changes;
}

class GradebookMapping {
  const GradebookMapping({required this.sheet, required this.headerRow, required this.idColumn, required this.fills});
  final String sheet;
  final int headerRow;
  final String idColumn;
  final List<({String column, String source})> fills;

  Map<String, Object> toJson() => {
    'sheet': sheet,
    'header_row': headerRow,
    'id_column': idColumn,
    'fills': [
      for (final f in fills) {'column': f.column, 'source': f.source},
    ],
  };
}

class GradebookRepository {
  GradebookRepository(this._api);
  final ApiClient _api;

  Future<List<GradeSource>> sources(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/gradebook/sources');
    return [for (final s in res.data!['sources'] as List<dynamic>) GradeSource.fromJson(Map<String, dynamic>.from(s as Map))];
  });

  Future<GradebookLook> inspect(String cid, Uint8List file, {String? sheet}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/gradebook/inspect',
      data: {'file': base64Encode(file), 'sheet': ?sheet},
    );
    return GradebookLook.fromJson(res.data!);
  });

  Future<GradebookReport> preflight(String cid, Uint8List file, GradebookMapping mapping) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/gradebook/preflight',
      data: {'file': base64Encode(file), 'mapping': mapping.toJson()},
    );
    return GradebookReport.fromJson(res.data!);
  });

  Future<Uint8List> fill(String cid, Uint8List file, GradebookMapping mapping, String digest) => apiCall(() async {
    final res = await _api.dio.post<List<int>>(
      '/courses/$cid/gradebook/fill',
      data: {'file': base64Encode(file), 'mapping': mapping.toJson(), 'digest': digest},
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(res.data ?? const []);
  });
}

final gradebookRepositoryProvider = Provider<GradebookRepository>((ref) => GradebookRepository(ref.watch(apiClientProvider)));
