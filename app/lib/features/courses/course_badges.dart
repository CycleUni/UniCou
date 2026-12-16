import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// Counts on a course's tabs (`GET /courses/{cid}/badges`): assignments still to hand in (students; null for staff)
/// and discussion posts by others since 討論 was last opened. Announcements keep their own unread provider; exams
/// are counted from the live channel. [invitesExpiring] (staff) is the reminder on 名單.
class CourseBadges {
  const CourseBadges({this.assignments, this.discussions = 0, this.invitesExpiring});
  final int? assignments;
  final int discussions;

  /// Unclaimed invitations about to expire; null for students.
  final int? invitesExpiring;

  factory CourseBadges.fromJson(Map<String, dynamic> j) => CourseBadges(
    assignments: (j['assignments'] as num?)?.toInt(),
    discussions: (j['discussions'] as num?)?.toInt() ?? 0,
    invitesExpiring: (j['invites_expiring'] as num?)?.toInt(),
  );

  CourseBadges copyWith({int? discussions}) =>
      CourseBadges(assignments: assignments, discussions: discussions ?? this.discussions, invitesExpiring: invitesExpiring);
}

final courseBadgesProvider = NotifierProvider.autoDispose.family<CourseBadgesNotifier, CourseBadges?, String>(CourseBadgesNotifier.new);

class CourseBadgesNotifier extends Notifier<CourseBadges?> {
  CourseBadgesNotifier(this.courseId);
  final String courseId;

  @override
  CourseBadges? build() {
    refresh();
    return null;
  }

  /// Read again: when the course opens, on a tab switch and after the member acts (hands in work).
  Future<void> refresh() async {
    try {
      final api = ref.read(apiClientProvider);
      final res = await apiCall(() => api.dio.get<Map<String, dynamic>>('/courses/$courseId/badges'));
      if (ref.mounted) state = CourseBadges.fromJson(res.data!);
    } on Object {
      // No counts; every tab still works.
    }
  }

  /// 討論 was opened: its count goes away now and on the server.
  Future<void> discussionsSeen() async {
    final s = state;
    if (s != null) state = s.copyWith(discussions: 0);
    try {
      final api = ref.read(apiClientProvider);
      await apiCall(() => api.dio.put<void>('/courses/$courseId/discussions/seen'));
    } on Object {
      // Shown again next time; harmless.
    }
  }
}
