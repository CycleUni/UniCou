import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';

/// `GET /courses/{cid}/members` row (T-ROS-03).
class Member {
  const Member({
    required this.userId,
    required this.displayName,
    required this.email,
    required this.courseRole,
    this.studentNo,
    this.seatNo,
    this.activated = true,
  });

  factory Member.fromJson(Map<String, dynamic> j) => Member(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    email: j['email'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: (j['seat_no'] as num?)?.toInt(),
    courseRole: j['course_role'] as String? ?? 'student',
    activated: j['activated'] as bool? ?? true,
  );

  final String userId;
  final String displayName;
  final String email;
  final String? studentNo;
  final int? seatNo;
  final String courseRole;

  /// False for imported accounts that have not used their activation link yet (D-13).
  final bool activated;

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    return s.isEmpty ||
        displayName.toLowerCase().contains(s) ||
        email.toLowerCase().contains(s) ||
        (studentNo ?? '').toLowerCase().contains(s);
  }
}

class AddMemberResult {
  const AddMemberResult({required this.createdAccount, required this.alreadyMember});
  final bool createdAccount;
  final bool alreadyMember;
}

/// One previewed CSV row (T-ROS-02). `status`: new_account / existing_account / already_member / error.
class ImportRow {
  const ImportRow({required this.line, required this.email, required this.status, this.name, this.studentNo, this.error});

  factory ImportRow.fromJson(Map<String, dynamic> j) => ImportRow(
    line: (j['line'] as num).toInt(),
    email: j['email'] as String? ?? '',
    name: j['name'] as String?,
    studentNo: j['student_no'] as String?,
    status: j['status'] as String,
    error: j['error'] as String?,
  );

  final int line;
  final String email;
  final String? name;
  final String? studentNo;
  final String status;

  /// Validation i18n key when [status] is `error`.
  final String? error;

  bool get isError => status == 'error';
}

class ImportPreview {
  const ImportPreview({required this.importId, required this.rows, required this.summary});

  factory ImportPreview.fromJson(Map<String, dynamic> j) => ImportPreview(
    importId: j['import_id'] as String,
    rows: [for (final r in j['rows'] as List<dynamic>) ImportRow.fromJson(Map<String, dynamic>.from(r as Map))],
    summary: Map<String, int>.from((j['summary'] as Map).map((k, v) => MapEntry('$k', (v as num).toInt()))),
  );

  final String importId;
  final List<ImportRow> rows;

  /// total, new_accounts, existing_accounts, already_members, errors.
  final Map<String, int> summary;

  int get importable => (summary['new_accounts'] ?? 0) + (summary['existing_accounts'] ?? 0);
}

class ImportResult {
  const ImportResult({required this.createdAccounts, required this.added, required this.activationEmails});
  final int createdAccounts;
  final int added;
  final int activationEmails;
}

class RosterRepository {
  RosterRepository(this._api);
  final ApiClient _api;

  /// `role`: `student` (by seat number) or `staff`.
  Future<Page<Member>> members(String cid, {String role = 'student', String? cursor, int limit = 50}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid/members',
      queryParameters: {'role': role, 'limit': limit, 'cursor': ?cursor},
    );
    return Page.fromJson(res.data!, Member.fromJson);
  });

  Future<AddMemberResult> add(String cid, {required String email, String? displayName, String? studentNo}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/members',
      data: {
        'email': email,
        if (displayName != null && displayName.isNotEmpty) 'display_name': displayName,
        if (studentNo != null && studentNo.isNotEmpty) 'student_no': studentNo,
      },
    );
    return AddMemberResult(createdAccount: res.data!['created_account'] == true, alreadyMember: res.data!['already_member'] == true);
  });

  Future<void> remove(String cid, String uid) => apiCall(() => _api.dio.delete<void>('/courses/$cid/members/$uid'));

  /// Uploads the CSV as `text/csv` (the server also accepts `{csv}` JSON) and returns the preview.
  Future<ImportPreview> preview(String cid, String csv) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/roster-imports',
      data: csv,
      options: Options(contentType: 'text/csv; charset=utf-8'),
    );
    return ImportPreview.fromJson(res.data!);
  });

  Future<ImportResult> commit(String importId) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/roster-imports/$importId/commit');
    final d = res.data!;
    return ImportResult(
      createdAccounts: (d['created_accounts'] as num?)?.toInt() ?? 0,
      added: (d['added'] as num?)?.toInt() ?? 0,
      activationEmails: (d['activation_emails'] as num?)?.toInt() ?? 0,
    );
  });
}

final rosterRepositoryProvider = Provider<RosterRepository>((ref) => RosterRepository(ref.watch(apiClientProvider)));
