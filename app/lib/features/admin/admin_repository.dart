import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';

class AdminUser {
  const AdminUser({
    required this.id,
    required this.email,
    required this.displayName,
    required this.role,
    required this.teacherStatus,
    required this.isActive,
    required this.isBanned,
    required this.activated,
    required this.updatedAt,
  });

  factory AdminUser.fromJson(Map<String, dynamic> j) => AdminUser(
    id: j['id'] as String,
    email: j['email'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    role: roleFromWire(j['role'] as String? ?? 'student'),
    teacherStatus: j['teacher_status'] as String? ?? 'none',
    isActive: j['is_active'] as bool? ?? true,
    isBanned: j['is_banned'] as bool? ?? false,
    activated: j['activated'] as bool? ?? true,
    updatedAt: (j['updated_at'] as num).toInt(),
  );

  final String id;
  final String email;
  final String displayName;
  final GlobalRole role;
  final String teacherStatus;
  final bool isActive;
  final bool isBanned;
  final bool activated;

  /// Optimistic lock for PATCH (`expected_updated_at`).
  final int updatedAt;
}

class AuditEvent {
  const AuditEvent({
    required this.id,
    required this.action,
    required this.createdAt,
    this.actorId,
    this.courseId,
    this.targetType,
    this.targetId,
    this.requestId,
  });

  factory AuditEvent.fromJson(Map<String, dynamic> j) => AuditEvent(
    id: j['id'] as String,
    action: j['action'] as String,
    createdAt: (j['created_at'] as num).toInt(),
    actorId: j['actor_id'] as String?,
    courseId: j['course_id'] as String?,
    targetType: j['target_type'] as String?,
    targetId: j['target_id'] as String?,
    requestId: j['request_id'] as String?,
  );

  final String id;
  final String action;
  final int createdAt;
  final String? actorId;
  final String? courseId;
  final String? targetType;
  final String? targetId;
  final String? requestId;
}

class AdminRepository {
  AdminRepository(this._api);
  final ApiClient _api;

  Future<Page<AdminUser>> users({String? q, String? teacherStatus, String? cursor, int limit = 50}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/admin/users',
      queryParameters: {'limit': limit, 'q': ?(q == null || q.isEmpty ? null : q), 'teacher_status': ?teacherStatus, 'cursor': ?cursor},
    );
    return Page.fromJson(res.data!, AdminUser.fromJson);
  });

  /// Needs a recent sign-in (403 `auth.errRecentSignInRequired`); a stale [AdminUser.updatedAt] → 409.
  Future<AdminUser> update(AdminUser u, {String? teacherStatus, bool? isBanned, GlobalRole? role}) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/admin/users/${u.id}',
      data: {'expected_updated_at': u.updatedAt, 'teacher_status': ?teacherStatus, 'is_banned': ?isBanned, 'role': ?role?.name},
    );
    return AdminUser.fromJson(res.data!);
  });

  Future<Page<AuditEvent>> audit({String? cursor, int limit = 50}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/admin/audit', queryParameters: {'limit': limit, 'cursor': ?cursor});
    return Page.fromJson(res.data!, AuditEvent.fromJson);
  });
}

final adminRepositoryProvider = Provider<AdminRepository>((ref) => AdminRepository(ref.watch(apiClientProvider)));
