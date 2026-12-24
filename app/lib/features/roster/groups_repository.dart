import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/course_changed.dart';

/// A student inside a group (T-ROS-08). In the student view (S-ROS-01) classmates' [studentNo] is null.
class GroupMember {
  const GroupMember({required this.userId, required this.displayName, this.studentNo, this.seatNo});

  factory GroupMember.fromJson(Map<String, dynamic> j) => GroupMember(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: (j['seat_no'] as num?)?.toInt(),
  );

  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;
}

class CourseGroup {
  const CourseGroup({required this.id, required this.name, this.sort = 0, this.members = const []});

  factory CourseGroup.fromJson(Map<String, dynamic> j) => CourseGroup(
    id: j['id'] as String,
    name: j['name'] as String,
    sort: (j['sort'] as num?)?.toInt() ?? 0,
    members: [for (final m in j['members'] as List<dynamic>? ?? const []) GroupMember.fromJson(Map<String, dynamic>.from(m as Map))],
  );

  final String id;
  final String name;
  final int sort;
  final List<GroupMember> members;
}

/// `GET /courses/{cid}/groups`: staff get every group plus the ungrouped students; a student gets only
/// their own group (or none) and `ungrouped` is null.
class GroupsView {
  const GroupsView({required this.groups, this.ungrouped});

  factory GroupsView.fromJson(Map<String, dynamic> j) => GroupsView(
    groups: [for (final g in j['groups'] as List<dynamic>? ?? const []) CourseGroup.fromJson(Map<String, dynamic>.from(g as Map))],
    ungrouped: j['ungrouped'] == null
        ? null
        : [for (final m in j['ungrouped'] as List<dynamic>) GroupMember.fromJson(Map<String, dynamic>.from(m as Map))],
  );

  final List<CourseGroup> groups;
  final List<GroupMember>? ungrouped;

  /// Every student, by seat number (staff view).
  List<GroupMember> get allStudents {
    final all = [for (final g in groups) ...g.members, ...?ungrouped];
    all.sort((a, b) => (a.seatNo ?? 1 << 30).compareTo(b.seatNo ?? 1 << 30));
    return all;
  }

  /// The group a student is in, if any.
  CourseGroup? groupOf(String userId) {
    for (final g in groups) {
      if (g.members.any((m) => m.userId == userId)) return g;
    }
    return null;
  }
}

class GroupsRepository {
  GroupsRepository(this._api);
  final ApiClient _api;

  Future<GroupsView> list(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/groups');
    return GroupsView.fromJson(res.data!);
  });

  /// Without a name the server picks the next default group name ("Group NN" in Chinese).
  Future<CourseGroup> create(String cid, {String? name, List<String>? userIds}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/groups',
      data: {if (name != null && name.isNotEmpty) 'name': name, 'user_ids': ?userIds},
    );
    return CourseGroup.fromJson(res.data!);
  });

  Future<CourseGroup> rename(String gid, String name) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>('/groups/$gid', data: {'name': name});
    return CourseGroup.fromJson(res.data!);
  });

  Future<void> delete(String gid) => apiCall(() => _api.dio.delete<void>('/groups/$gid'));

  /// PUT semantics: the group ends up with exactly [userIds]; newcomers leave their old group.
  Future<CourseGroup> setMembers(String gid, List<String> userIds) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/groups/$gid/members', data: {'user_ids': userIds});
    return CourseGroup.fromJson(res.data!);
  });

  /// T-ROS-09: replaces every group with [count] random, balanced groups.
  Future<GroupsView> auto(String cid, int count) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/groups/auto', data: {'group_count': count});
    return GroupsView.fromJson(res.data!);
  });

  Future<void> disbandAll(String cid) => apiCall(() => _api.dio.delete<void>('/courses/$cid/groups'));
}

final groupsRepositoryProvider = Provider<GroupsRepository>((ref) => GroupsRepository(ref.watch(apiClientProvider)));

final groupsProvider = FutureProvider.autoDispose.family<GroupsView, String>((ref, cid) {
  final repo = ref.watch(groupsRepositoryProvider);
  return ref.read(hintLedgerProvider((cid, 'groups'))).during(() => repo.list(cid));
}, retry: noRetry);
