import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/network/static_template.dart';
import '../../shared/paging/paged.dart';

/// `GET /courses/{cid}/members` row (T-ROS-03).
class Member {
  const Member({
    required this.userId,
    required this.displayName,
    required this.email,
    required this.courseRole,
    this.studentNo,
    this.studentNoState,
    this.studentNoTaken,
    this.seatNo,
    this.activated = true,
    this.joinedVia,
    this.inviteExpiresAt,
    this.duplicates = const [],
    this.mergeRefused,
    this.auditing = false,
  });

  factory Member.fromJson(Map<String, dynamic> j) => Member(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    email: j['email'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    studentNoState: j['student_no_state'] as String?,
    studentNoTaken: j['student_no'] == null ? j['student_no_taken'] as String? : null,
    seatNo: (j['seat_no'] as num?)?.toInt(),
    courseRole: j['course_role'] as String? ?? 'student',
    activated: j['activated'] as bool? ?? true,
    joinedVia: j['joined_via'] as String?,
    inviteExpiresAt: (j['invite_expires_at'] as num?)?.toInt(),
    duplicates: [
      for (final d in j['duplicates'] as List<dynamic>? ?? const []) DuplicateAccount.fromJson(Map<String, dynamic>.from(d as Map)),
    ],
    mergeRefused: j['merge_refused'] is Map ? MergeRefusal.fromJson(Map<String, dynamic>.from(j['merge_refused'] as Map)) : null,
    auditing: j['auditing'] as bool? ?? false,
  );

  final String userId;
  final String displayName;
  final String email;
  final String? studentNo;

  /// `claimed` (typed in when joining, not on the roster yet) / `confirmed` / `conflict` (SDD §22.69); null = no number.
  final String? studentNoState;

  /// The number they joined with and did not get, as somebody in the course held it (SDD §22.69); null once they have a number.
  final String? studentNoTaken;
  final int? seatNo;
  final String courseRole;

  bool get isClaimed => studentNoState == 'claimed';
  bool get isConflict => studentNoState == 'conflict';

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

  /// Auditing (SDD §22.43): takes part, counts in no statistic or grade.
  final bool auditing;

  Member withSeat(int? seat) => Member(
    userId: userId,
    displayName: displayName,
    email: email,
    courseRole: courseRole,
    studentNo: studentNo,
    studentNoState: studentNoState,
    studentNoTaken: studentNoTaken,
    seatNo: seat,
    activated: activated,
    joinedVia: joinedVia,
    inviteExpiresAt: inviteExpiresAt,
    duplicates: duplicates,
    mergeRefused: mergeRefused,
    auditing: auditing,
  );

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    return s.isEmpty ||
        displayName.toLowerCase().contains(s) ||
        email.toLowerCase().contains(s) ||
        (studentNo ?? studentNoTaken ?? '').toLowerCase().contains(s);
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

  /// Backend code such as `auth.errMergeBusy`.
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
  const MemberPage(super.items, super.nextCursor, this.invites, {this.studentNoConflicts = 0});
  final InviteSummary invites;

  /// Students whose number is in conflict, the whole course (SDD §22.69).
  final int studentNoConflicts;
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

/// One previewed row (T-ROS-02). `status`: new_account / existing_account / already_member / error; in a comparison by
/// student number: matched / confirm / name_differs / conflict / not_joined / error (SDD §22.88).
class ImportRow {
  const ImportRow({
    required this.line,
    required this.email,
    required this.status,
    this.name,
    this.studentNo,
    this.group,
    this.error,
    this.auditing = false,
    this.claimedBy,
    this.nameUnclear = false,
    this.noName = false,
    this.userId,
    this.displayName,
  });

  factory ImportRow.fromJson(Map<String, dynamic> j) => ImportRow(
    line: (j['line'] as num).toInt(),
    email: j['email'] as String? ?? '',
    name: j['name'] as String?,
    studentNo: j['student_no'] as String?,
    group: j['group'] as String?,
    status: j['status'] as String,
    error: j['error'] as String?,
    auditing: j['auditing'] as bool? ?? false,
    claimedBy: j['claim_conflict'] is Map ? (j['claim_conflict'] as Map)['display_name'] as String? : null,
    nameUnclear: j['name_unclear'] as bool? ?? false,
    noName: j['no_name'] as bool? ?? false,
    userId: j['user_id'] as String?,
    displayName: j['display_name'] as String?,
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

  /// An existing member who is auditing now: importing makes them a counted student.
  final bool auditing;

  /// The member who typed this row's number in themselves (SDD §22.69): the row imports and both are marked as a conflict.
  final String? claimedBy;

  /// The name has a character that could not be read (shown as 〓).
  final bool nameUnclear;

  /// In a comparison: the file had no name for this student, so staff must verify who holds the number.
  final bool noName;

  /// In a comparison: the member who holds the number, and the name on their account.
  final String? userId;
  final String? displayName;

  bool get isError => status == 'error';
}

class ImportPreview {
  const ImportPreview({
    required this.importId,
    required this.rows,
    required this.summary,
    this.groups = const [],
    this.missing = const [],
    this.frozen = false,
    this.source = 'table',
    this.isMatch = false,
  });

  factory ImportPreview.fromJson(Map<String, dynamic> j) => ImportPreview(
    importId: j['import_id'] as String,
    rows: [for (final r in j['rows'] as List<dynamic>) ImportRow.fromJson(Map<String, dynamic>.from(r as Map))],
    summary: {
      for (final e in (j['summary'] as Map).entries)
        if (e.value case final num n) '${e.key}': n.toInt(),
    },
    groups: [for (final g in j['groups'] as List<dynamic>? ?? const []) ImportGroup.fromJson(Map<String, dynamic>.from(g as Map))],
    missing: [for (final m in j['missing'] as List<dynamic>? ?? const []) RosterPerson.fromJson(Map<String, dynamic>.from(m as Map))],
    frozen: j['frozen'] as bool? ?? false,
    source: j['source'] as String? ?? 'table',
    isMatch: j['mode'] == 'match',
  );

  final String importId;

  /// The file only has student numbers: they are compared with the members', and nobody is added (SDD §22.88).
  final bool isMatch;

  /// What the file was recognized as: `table`, or a report (`chihlee`, `zuvio_attendance`).
  final String source;
  final List<ImportRow> rows;

  /// total, new_accounts, existing_accounts, already_members, errors, claim_conflicts; in a comparison: total, matched,
  /// confirm, name_differs, conflicts, not_joined, errors.
  final Map<String, int> summary;

  /// Rows whose number a member typed in themselves; they import, and staff settle them on the roster.
  int get claimConflicts => summary['claim_conflicts'] ?? 0;

  /// Groups named in the file (T-ROS-10), created on commit when they do not exist yet.
  final List<ImportGroup> groups;

  /// Counted students of the course whose e-mail (in a comparison: number) is not in the file. Importing removes nobody.
  final List<RosterPerson> missing;

  /// The roster is frozen: nothing can be added.
  final bool frozen;

  /// Rows the commit adds, or turns from auditing into counted students.
  int get importable => (summary['new_accounts'] ?? 0) + (summary['existing_accounts'] ?? 0) + rows.where((r) => r.auditing).length;
}

/// The class list staff kept for later comparisons (SDD §22.89). The API says how many are on it, never who.
class SavedRoster {
  const SavedRoster({required this.rows, required this.savedAt, required this.toConfirm});
  final int rows;
  final DateTime savedAt;

  /// Members whose number is on the list and not confirmed yet.
  final int toConfirm;
}

/// A student named in a difference report (SDD §22.43).
class RosterPerson {
  const RosterPerson({this.userId, this.displayName, this.email, this.studentNo, this.active = true});

  factory RosterPerson.fromJson(Map<String, dynamic> j) => RosterPerson(
    userId: j['user_id'] as String?,
    displayName: j['display_name'] as String?,
    email: j['email'] as String?,
    studentNo: j['student_no'] as String?,
    active: j['active'] as bool? ?? true,
  );

  /// Null for a student a frozen roster did not take in.
  final String? userId;
  final String? displayName;
  final String? email;
  final String? studentNo;

  /// Still in the course now.
  final bool active;

  String get label => [?studentNo, ?displayName, ?email].join(' · ');
}

class RosterDiff {
  const RosterDiff({
    required this.id,
    required this.source,
    required this.applied,
    required this.createdAt,
    this.createdBy,
    this.added = const [],
    this.removed = const [],
    this.missing = const [],
  });

  factory RosterDiff.fromJson(Map<String, dynamic> j) {
    List<RosterPerson> people(String key) => [
      for (final p in j[key] as List<dynamic>? ?? const []) RosterPerson.fromJson(Map<String, dynamic>.from(p as Map)),
    ];
    return RosterDiff(
      id: j['id'] as String,
      source: j['source'] as String? ?? 'import',
      applied: j['applied'] as bool? ?? true,
      createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
      createdBy: j['created_by_name'] as String?,
      added: people('added'),
      removed: people('removed'),
      missing: people('missing'),
    );
  }

  final String id;

  /// `import` or `sync`.
  final String source;

  /// False: the roster was frozen, so nothing was changed.
  final bool applied;
  final int createdAt;
  final String? createdBy;
  final List<RosterPerson> added;
  final List<RosterPerson> removed;
  final List<RosterPerson> missing;
}

/// One freezing of the official roster, and its lifting if it was.
class RosterFreeze {
  const RosterFreeze({required this.frozenAt, required this.studentCount, this.frozenBy, this.unfrozenAt, this.unfrozenBy});

  factory RosterFreeze.fromJson(Map<String, dynamic> j) => RosterFreeze(
    frozenAt: (j['frozen_at'] as num?)?.toInt() ?? 0,
    studentCount: (j['student_count'] as num?)?.toInt() ?? 0,
    frozenBy: j['frozen_by_name'] as String?,
    unfrozenAt: (j['unfrozen_at'] as num?)?.toInt(),
    unfrozenBy: j['unfrozen_by_name'] as String?,
  );

  final int frozenAt;
  final int studentCount;
  final String? frozenBy;
  final int? unfrozenAt;
  final String? unfrozenBy;
}

class FreezeState {
  const FreezeState({this.frozen, this.history = const []});

  factory FreezeState.fromJson(Map<String, dynamic> j) => FreezeState(
    frozen: j['frozen'] is Map ? RosterFreeze.fromJson(Map<String, dynamic>.from(j['frozen'] as Map)) : null,
    history: [for (final f in j['history'] as List<dynamic>? ?? const []) RosterFreeze.fromJson(Map<String, dynamic>.from(f as Map))],
  );

  final RosterFreeze? frozen;
  final List<RosterFreeze> history;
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
  const ImportResult({
    required this.createdAccounts,
    required this.added,
    required this.pendingInvitations,
    this.grouped = 0,
    this.promoted = 0,
  });
  final int createdAccounts;
  final int added;

  /// Accounts in this import still waiting to be claimed by a Google / Apple sign-in (nothing is mailed).
  final int pendingInvitations;

  /// Students placed in a group from the file (T-ROS-10).
  final int grouped;

  /// Auditing members who became counted students because the file lists them.
  final int promoted;
}

class MatchResult {
  const MatchResult({required this.confirmed, this.changed = 0, this.grouped = 0});
  final int confirmed;

  /// Chosen members left out because their number, name or place in the course changed after the preview.
  final int changed;
  final int grouped;
}

class RosterRepository {
  RosterRepository(this._api);
  final ApiClient _api;

  /// `role`: `student` (by seat number) or `staff`.
  /// [studentNoState] (`claimed` | `conflict`) narrows the students to the numbers staff have to look at.
  Future<MemberPage> members(String cid, {String role = 'student', String? cursor, int limit = 50, String? studentNoState}) =>
      apiCall(() async {
        final res = await _api.dio.get<Map<String, dynamic>>(
          '/courses/$cid/members',
          queryParameters: {'role': role, 'limit': limit, 'cursor': ?cursor, 'student_no_state': ?studentNoState},
        );
        final page = Page.fromJson(res.data!, Member.fromJson);
        return MemberPage(
          page.items,
          page.nextCursor,
          InviteSummary.fromJson(res.data!['invites']),
          studentNoConflicts: (res.data!['student_no_conflicts'] as num?)?.toInt() ?? 0,
        );
      });

  /// SDD §22.69: keep the number the member holds (anyone else claiming it loses it), set another, or clear it.
  Future<void> confirmStudentNo(String cid, String uid) => _settleStudentNo(cid, uid, const {});
  Future<void> setStudentNo(String cid, String uid, String studentNo) => _settleStudentNo(cid, uid, {'student_no': studentNo});
  Future<void> clearStudentNo(String cid, String uid) => _settleStudentNo(cid, uid, const {'student_no': null});

  Future<void> _settleStudentNo(String cid, String uid, Map<String, dynamic> body) =>
      apiCall(() => _api.dio.patch<Map<String, dynamic>>('/courses/$cid/members/$uid/student-no', data: body));

  /// Renews the invitation of [userId], or every unclaimed one of the course.
  Future<InviteRenewal> renewInvites(String cid, {String? userId}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      userId == null ? '/courses/$cid/invites/renew' : '/courses/$cid/members/$userId/invite/renew',
    );
    return InviteRenewal.fromJson(res.data!);
  });

  Future<AddMemberResult> add(String cid, {required String email, String? displayName, String? studentNo, bool auditing = false}) =>
      apiCall(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
          '/courses/$cid/members',
          data: {
            'email': email,
            if (displayName != null && displayName.isNotEmpty) 'display_name': displayName,
            if (studentNo != null && studentNo.isNotEmpty) 'student_no': studentNo,
            if (auditing) 'auditing': true,
          },
        );
        return AddMemberResult(createdAccount: res.data!['created_account'] == true, alreadyMember: res.data!['already_member'] == true);
      });

  Future<void> remove(String cid, String uid) => apiCall(() => _api.dio.delete<void>('/courses/$cid/members/$uid'));

  /// Downloadable roster template (`format` csv / xlsx, `kind` full / numbers, `lang` zh / en): the site's static file
  /// first (no Worker run), else the API route.
  Future<Uint8List> template(String cid, {String format = 'xlsx', String kind = 'full', String lang = 'zh'}) => apiCall(() async {
    final stem = kind == 'numbers' ? 'roster-numbers-template' : 'roster-import-template';
    final file = await staticTemplate(_api, '$stem${lang == 'en' ? '-en' : ''}.$format');
    if (file != null) return file;
    final res = await _api.dio.get<List<int>>(
      '/courses/$cid/roster-imports/template',
      queryParameters: {'format': format, 'kind': kind, 'lang': lang},
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(res.data ?? const []);
  });

  /// Sends a csv file as text, where files are not converted (the native apps). Only UTF-8: anything else would turn names into
  /// other characters.
  Future<ImportPreview> previewCsv(String cid, Uint8List file) => apiCall(() async {
    final String csv;
    try {
      csv = utf8.decode(file);
    } on FormatException {
      throw const AppError(code: 'common.errValidation', fields: {'csv': 'roster.validation.fileNeedsWeb'});
    }
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/roster-imports', data: {'csv': csv});
    return ImportPreview.fromJson(res.data!);
  });

  /// Sends what a [RosterConverter] read from a file, instead of the file.
  Future<ImportPreview> previewConverted(String cid, String converted) => apiCall(() async {
    final j = jsonDecode(converted) as Map<String, dynamic>;
    if (j['error'] case final String key) throw AppError(code: 'common.errValidation', fields: {'csv': key});
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/roster-imports', data: {'source': j['source'], 'rows': j['rows']});
    return ImportPreview.fromJson(res.data!);
  });

  /// T-ROS-05: lines of `<student number or email>\t<name>[\t<group>]` pasted from a spreadsheet.
  Future<ImportPreview> previewPaste(String cid, String paste) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/roster-imports', data: {'paste': paste});
    return ImportPreview.fromJson(res.data!);
  });

  /// The kept class list; null when there is none (or it is no longer valid).
  Future<SavedRoster?> savedRoster(String cid) => apiCall(() async {
    final d = (await _api.dio.get<Map<String, dynamic>>('/courses/$cid/roster-list')).data!;
    if (d['saved'] != true) return null;
    return SavedRoster(
      rows: (d['rows'] as num).toInt(),
      savedAt: DateTime.fromMillisecondsSinceEpoch((d['saved_at'] as num).toInt()),
      toConfirm: (d['to_confirm'] as num).toInt(),
    );
  });

  /// Keeps the list of a comparison, instead of the one kept before: number, name and group only.
  Future<void> saveRoster(String cid, ImportPreview preview) => apiCall(
    () => _api.dio.put<void>(
      '/courses/$cid/roster-list',
      data: {
        'rows': [
          for (final r in preview.rows)
            if (!r.isError) {'student_no': r.studentNo, 'name': r.name ?? '', 'group': r.group},
        ],
      },
    ),
  );

  Future<void> deleteSavedRoster(String cid) => apiCall(() => _api.dio.delete<void>('/courses/$cid/roster-list'));

  /// Compares the members with the kept list.
  Future<ImportPreview> previewSaved(String cid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/roster-imports', data: {'saved': true});
    return ImportPreview.fromJson(res.data!);
  });

  /// T-ROS-07: put [userId] right after [afterUserId] (null = first seat). Returns user id → new seat.
  Future<Map<String, int>> moveSeat(String cid, {required String userId, required String? afterUserId}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/members/reorder',
      data: {'user_id': userId, 'after_user_id': afterUserId},
    );
    return {for (final r in res.data!['students'] as List<dynamic>) (r as Map)['user_id'] as String: (r['seat_no'] as num).toInt()};
  });

  /// Confirms the numbers of these members of a comparison, and applies the file's groups (SDD §22.88).
  Future<MatchResult> confirmNumbers(String importId, List<String> userIds) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/roster-imports/$importId/confirm-numbers', data: {'user_ids': userIds});
    int n(String k) => (res.data![k] as num?)?.toInt() ?? 0;
    return MatchResult(confirmed: n('confirmed'), changed: n('changed'), grouped: n('grouped'));
  });

  Future<ImportResult> commit(String importId) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/roster-imports/$importId/commit');
    final d = res.data!;
    return ImportResult(
      createdAccounts: (d['created_accounts'] as num?)?.toInt() ?? 0,
      added: (d['added'] as num?)?.toInt() ?? 0,
      pendingInvitations: (d['pending_invitations'] as num?)?.toInt() ?? 0,
      grouped: (d['grouped'] as num?)?.toInt() ?? 0,
      promoted: (d['promoted'] as num?)?.toInt() ?? 0,
    );
  });

  /// Add/drop: switch a member to or from auditing (SDD §22.43).
  Future<void> setAuditing(String cid, String uid, bool auditing) =>
      apiCall(() => _api.dio.patch<void>('/courses/$cid/members/$uid', data: {'auditing': auditing}));

  Future<List<RosterDiff>> diffs(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/roster-diffs');
    return [for (final d in res.data!['results'] as List<dynamic>) RosterDiff.fromJson(Map<String, dynamic>.from(d as Map))];
  });

  Future<FreezeState> freezeState(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/roster-freeze');
    return FreezeState.fromJson(res.data!);
  });

  /// Course teachers only.
  Future<FreezeState> setFrozen(String cid, bool frozen) => apiCall(() async {
    final res = frozen
        ? await _api.dio.post<Map<String, dynamic>>('/courses/$cid/roster-freeze')
        : await _api.dio.delete<Map<String, dynamic>>('/courses/$cid/roster-freeze');
    return FreezeState.fromJson(res.data!);
  });
}

final rosterRepositoryProvider = Provider<RosterRepository>((ref) => RosterRepository(ref.watch(apiClientProvider)));

final savedRosterProvider = FutureProvider.autoDispose.family<SavedRoster?, String>(
  (ref, cid) => ref.watch(rosterRepositoryProvider).savedRoster(cid),
  retry: (_, _) => null,
);
