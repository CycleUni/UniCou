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
    this.joinedVia,
    this.inviteExpiresAt,
    this.duplicates = const [],
    this.mergeRefused,
  });

  factory Member.fromJson(Map<String, dynamic> j) => Member(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    email: j['email'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: (j['seat_no'] as num?)?.toInt(),
    courseRole: j['course_role'] as String? ?? 'student',
    activated: j['activated'] as bool? ?? true,
    joinedVia: j['joined_via'] as String?,
    inviteExpiresAt: (j['invite_expires_at'] as num?)?.toInt(),
    duplicates: [
      for (final d in j['duplicates'] as List<dynamic>? ?? const []) DuplicateAccount.fromJson(Map<String, dynamic>.from(d as Map)),
    ],
    mergeRefused: j['merge_refused'] is Map ? MergeRefusal.fromJson(Map<String, dynamic>.from(j['merge_refused'] as Map)) : null,
  );

  final String userId;
  final String displayName;
  final String email;
  final String? studentNo;
  final int? seatNo;
  final String courseRole;

  /// False while the account is a pending invitation: not yet claimed by a Google / Apple sign-in with this e-mail.
  final bool activated;

  /// `join_code`, `import`, … : how the member got into the course.
  final String? joinedVia;

  /// When the pending invitation lapses (server ms); null once claimed.
  final int? inviteExpiresAt;

  /// Other members who may be the same person (students only, SDD §22.37). A guess; nothing acts on it.
  final List<DuplicateAccount> duplicates;

  /// The latest account merge of this member that was refused.
  final MergeRefusal? mergeRefused;

  Member withSeat(int? seat) => Member(
    userId: userId,
    displayName: displayName,
    email: email,
    courseRole: courseRole,
    studentNo: studentNo,
    seatNo: seat,
    activated: activated,
    joinedVia: joinedVia,
    inviteExpiresAt: inviteExpiresAt,
    duplicates: duplicates,
    mergeRefused: mergeRefused,
  );

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    return s.isEmpty ||
        displayName.toLowerCase().contains(s) ||
        email.toLowerCase().contains(s) ||
        (studentNo ?? '').toLowerCase().contains(s);
  }
}

class DuplicateAccount {
  const DuplicateAccount({
    required this.userId,
    required this.displayName,
    required this.email,
    required this.activated,
    required this.reason,
  });

  factory DuplicateAccount.fromJson(Map<String, dynamic> j) => DuplicateAccount(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    email: j['email'] as String? ?? '',
    activated: j['activated'] as bool? ?? true,
    reason: j['reason'] as String? ?? 'name',
  );

  final String userId;
  final String displayName;
  final String email;
  final bool activated;

  /// `student_no` or `name`.
  final String reason;
}

class MergeRefusal {
  const MergeRefusal({required this.reason, required this.at});

  factory MergeRefusal.fromJson(Map<String, dynamic> j) =>
      MergeRefusal(reason: j['reason'] as String? ?? '', at: (j['at'] as num?)?.toInt() ?? 0);

  /// Backend code such as `auth.errMergeSharedCourse`.
  final String reason;
  final int at;
}

/// The course's unclaimed invitations (`invites` beside the member page; the whole course, pending TAs included).
class InviteSummary {
  const InviteSummary({this.pending = 0, this.expiringSoon = 0, this.warningDays = 14});

  factory InviteSummary.fromJson(Object? j) {
    if (j is! Map) return const InviteSummary();
    return InviteSummary(
      pending: (j['pending'] as num?)?.toInt() ?? 0,
      expiringSoon: (j['expiring_soon'] as num?)?.toInt() ?? 0,
      warningDays: (j['warning_days'] as num?)?.toInt() ?? 14,
    );
  }

  final int pending;
  final int expiringSoon;
  final int warningDays;
}

class MemberPage extends Page<Member> {
  const MemberPage(super.items, super.nextCursor, this.invites);
  final InviteSummary invites;
}

class InviteRenewal {
  const InviteRenewal({this.renewed = 0, this.activated = 0, this.notRenewed = 0, this.expiresAt});

  factory InviteRenewal.fromJson(Map<String, dynamic> j) => InviteRenewal(
    renewed: (j['renewed'] as num?)?.toInt() ?? 0,
    activated: (j['activated'] as num?)?.toInt() ?? 0,
    notRenewed: (j['not_renewed'] as num?)?.toInt() ?? 0,
    expiresAt: (j['invite_expires_at'] as num?)?.toInt(),
  );

  final int renewed;
  final int activated;
  final int notRenewed;
  final int? expiresAt;
}

class AddMemberResult {
  const AddMemberResult({required this.createdAccount, required this.alreadyMember});
  final bool createdAccount;
  final bool alreadyMember;
}

/// One previewed CSV row (T-ROS-02). `status`: new_account / existing_account / already_member / error.
class ImportRow {
  const ImportRow({required this.line, required this.email, required this.status, this.name, this.studentNo, this.group, this.error});

  factory ImportRow.fromJson(Map<String, dynamic> j) => ImportRow(
    line: (j['line'] as num).toInt(),
    email: j['email'] as String? ?? '',
    name: j['name'] as String?,
    studentNo: j['student_no'] as String?,
    group: j['group'] as String?,
    status: j['status'] as String,
    error: j['error'] as String?,
  );

  final int line;
  final String email;
  final String? name;
  final String? studentNo;

  /// T-ROS-10: group named in the file; null = none.
  final String? group;
  final String status;

  /// Validation i18n key when [status] is `error`.
  final String? error;

  bool get isError => status == 'error';
}

class ImportPreview {
  const ImportPreview({required this.importId, required this.rows, required this.summary, this.groups = const []});

  factory ImportPreview.fromJson(Map<String, dynamic> j) => ImportPreview(
    importId: j['import_id'] as String,
    rows: [for (final r in j['rows'] as List<dynamic>) ImportRow.fromJson(Map<String, dynamic>.from(r as Map))],
    summary: Map<String, int>.from((j['summary'] as Map).map((k, v) => MapEntry('$k', (v as num).toInt()))),
    groups: [for (final g in j['groups'] as List<dynamic>? ?? const []) ImportGroup.fromJson(Map<String, dynamic>.from(g as Map))],
  );

  final String importId;
  final List<ImportRow> rows;

  /// total, new_accounts, existing_accounts, already_members, errors.
  final Map<String, int> summary;

  /// Groups named in the file (T-ROS-10), created on commit when they do not exist yet.
  final List<ImportGroup> groups;

  int get importable => (summary['new_accounts'] ?? 0) + (summary['existing_accounts'] ?? 0);
}

class ImportGroup {
  const ImportGroup({required this.name, required this.rows, required this.exists});

  factory ImportGroup.fromJson(Map<String, dynamic> j) =>
      ImportGroup(name: j['name'] as String, rows: (j['rows'] as num?)?.toInt() ?? 0, exists: j['exists'] as bool? ?? false);

  final String name;
  final int rows;
  final bool exists;
}

class ImportResult {
  const ImportResult({required this.createdAccounts, required this.added, required this.pendingInvitations, this.grouped = 0});
  final int createdAccounts;
  final int added;

  /// Accounts in this import still waiting to be claimed by a Google / Apple sign-in (nothing is mailed).
  final int pendingInvitations;

  /// Students placed in a group from the file (T-ROS-10).
  final int grouped;
}

class RosterRepository {
  RosterRepository(this._api);
  final ApiClient _api;

  /// `role`: `student` (by seat number) or `staff`.
  Future<MemberPage> members(String cid, {String role = 'student', String? cursor, int limit = 50}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid/members',
      queryParameters: {'role': role, 'limit': limit, 'cursor': ?cursor},
    );
    final page = Page.fromJson(res.data!, Member.fromJson);
    return MemberPage(page.items, page.nextCursor, InviteSummary.fromJson(res.data!['invites']));
  });

  /// Renews the invitation of [userId], or every unclaimed one of the course.
  Future<InviteRenewal> renewInvites(String cid, {String? userId}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      userId == null ? '/courses/$cid/invites/renew' : '/courses/$cid/members/$userId/invite/renew',
    );
    return InviteRenewal.fromJson(res.data!);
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
  /// [emailDomain] (T-ROS-06) turns bare student numbers into `<no>@<domain>`.
  Future<ImportPreview> preview(String cid, String csv, {String? emailDomain}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/roster-imports',
      data: csv,
      queryParameters: {'email_domain': ?_domain(emailDomain)},
      options: Options(contentType: 'text/csv; charset=utf-8'),
    );
    return ImportPreview.fromJson(res.data!);
  });

  /// T-ROS-05: lines of "<學號 or email>\t<姓名>[\t<組別>]" pasted from a spreadsheet.
  Future<ImportPreview> previewPaste(String cid, String paste, {String? emailDomain}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/roster-imports',
      data: {'paste': paste, 'email_domain': ?_domain(emailDomain)},
    );
    return ImportPreview.fromJson(res.data!);
  });

  String? _domain(String? d) => d == null || d.trim().isEmpty ? null : d.trim();

  /// T-ROS-07: put [userId] right after [afterUserId] (null = first seat). Returns user id → new seat.
  Future<Map<String, int>> moveSeat(String cid, {required String userId, required String? afterUserId}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/members/reorder',
      data: {'user_id': userId, 'after_user_id': afterUserId},
    );
    return {for (final r in res.data!['students'] as List<dynamic>) (r as Map)['user_id'] as String: (r['seat_no'] as num).toInt()};
  });

  Future<ImportResult> commit(String importId) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/roster-imports/$importId/commit');
    final d = res.data!;
    return ImportResult(
      createdAccounts: (d['created_accounts'] as num?)?.toInt() ?? 0,
      added: (d['added'] as num?)?.toInt() ?? 0,
      pendingInvitations: (d['pending_invitations'] as num?)?.toInt() ?? 0,
      grouped: (d['grouped'] as num?)?.toInt() ?? 0,
    );
  });
}

final rosterRepositoryProvider = Provider<RosterRepository>((ref) => RosterRepository(ref.watch(apiClientProvider)));
