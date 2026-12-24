import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/course_changed.dart';

/// `GET /courses/{cid}/tas` row (T-AUTH-02, D-11).
class Ta {
  const Ta({
    required this.userId,
    required this.email,
    required this.displayName,
    required this.globalRole,
    required this.activated,
    required this.addedAt,
  });

  factory Ta.fromJson(Map<String, dynamic> j) => Ta(
    userId: j['user_id'] as String,
    email: j['email'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    globalRole: j['global_role'] as String? ?? 'ta',
    activated: j['activated'] as bool? ?? true,
    addedAt: (j['added_at'] as num?)?.toInt() ?? 0,
  );

  final String userId;
  final String email;
  final String displayName;

  /// `ta` or `teacher` (teachers may assist in other courses).
  final String globalRole;

  /// False while the account is a pending invitation (claimed by a Google / Apple sign-in with this e-mail).
  final bool activated;
  final int addedAt;
}

class AddTaResult {
  const AddTaResult({required this.ta, required this.createdAccount, required this.alreadyMember});
  final Ta ta;
  final bool createdAccount;
  final bool alreadyMember;
}

/// Course owner only; the backend answers 403 to anyone else.
class TasRepository {
  TasRepository(this._api);
  final ApiClient _api;

  Future<List<Ta>> list(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/tas');
    return [for (final r in res.data!['results'] as List<dynamic>) Ta.fromJson(Map<String, dynamic>.from(r as Map))];
  });

  /// 201 new seat / 200 already a TA. Unknown emails get a pending `ta` invitation (nothing is mailed).
  Future<AddTaResult> add(String cid, {required String email, String? displayName}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/tas',
      data: {'email': email, if (displayName != null && displayName.isNotEmpty) 'display_name': displayName},
    );
    final d = res.data!;
    return AddTaResult(
      ta: Ta.fromJson(Map<String, dynamic>.from(d['ta'] as Map)),
      createdAccount: d['created_account'] == true,
      alreadyMember: d['already_member'] == true,
    );
  });

  Future<void> remove(String cid, String uid) => apiCall(() => _api.dio.delete<void>('/courses/$cid/tas/$uid'));
}

/// SDD §22.14: a teacher or TA with their level in the course.
enum StaffLevel { primary, teacher, ta }

StaffLevel staffLevelFromWire(String? s) => switch (s) {
  'primary' => StaffLevel.primary,
  'teacher' => StaffLevel.teacher,
  _ => StaffLevel.ta,
};

/// `GET /courses/{cid}/staff` row.
class StaffMember {
  const StaffMember({required this.userId, required this.displayName, required this.email, required this.level});

  factory StaffMember.fromJson(Map<String, dynamic> j) => StaffMember(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    email: j['email'] as String? ?? '',
    level: staffLevelFromWire(j['level'] as String?),
  );

  final String userId;
  final String displayName;
  final String email;
  final StaffLevel level;
}

class StaffRepository {
  StaffRepository(this._api);
  final ApiClient _api;

  Future<List<StaffMember>> list(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/staff');
    return [for (final r in res.data!['results'] as List<dynamic>) StaffMember.fromJson(Map<String, dynamic>.from(r as Map))];
  });

  /// An existing teacher account; a TA of the course is promoted. Returns whether they already were a teacher.
  Future<bool> addTeacher(String cid, String email) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/teachers', data: {'email': email});
    return res.data!['already_member'] == true;
  });

  /// The primary teacher removes a co-teacher, or a co-teacher leaves (their own id).
  Future<void> removeTeacher(String cid, String uid) => apiCall(() => _api.dio.delete<void>('/courses/$cid/teachers/$uid'));
}

final staffRepositoryProvider = Provider<StaffRepository>((ref) => StaffRepository(ref.watch(apiClientProvider)));

final staffProvider = FutureProvider.autoDispose.family<List<StaffMember>, String>((ref, cid) {
  final repo = ref.watch(staffRepositoryProvider);
  return ref.read(hintLedgerProvider((cid, 'staff'))).during(() => repo.list(cid));
}, retry: noRetry);

final tasRepositoryProvider = Provider<TasRepository>((ref) => TasRepository(ref.watch(apiClientProvider)));

final tasProvider = FutureProvider.autoDispose.family<List<Ta>, String>(
  (ref, cid) => ref.watch(tasRepositoryProvider).list(cid),
  retry: noRetry,
);
