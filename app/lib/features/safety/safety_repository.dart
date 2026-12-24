import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// What a report is about (SDD §22.63).
enum ReportKind {
  reply('reply'),
  question('question'),
  user('user'),

  /// A question set seen behind its share link (SDD §22.82).
  questionSet('question_set');

  const ReportKind(this.wire);

  /// Its name in the API.
  final String wire;
}

/// Why it is reported.
enum ReportReason { spam, harassment, inappropriate, other }

/// Backend limit on a report's note.
const reportNoteMax = 500;

/// Someone I blocked (`GET /me/blocks`).
class BlockedUser {
  const BlockedUser({required this.userId, required this.displayName, this.username});

  factory BlockedUser.fromJson(Map<String, dynamic> j) =>
      BlockedUser(userId: j['user_id'] as String, displayName: j['display_name'] as String? ?? '', username: j['username'] as String?);

  final String userId;
  final String displayName;
  final String? username;
}

/// An open report, as course staff see it (`GET /courses/{cid}/reports`). Who reported is never shown.
class ContentReport {
  const ContentReport({
    required this.id,
    required this.kind,
    required this.reason,
    this.note,
    this.createdAt = 0,
    this.topicId,
    this.body,
    this.removed = false,
    this.authorName,
  });

  factory ContentReport.fromJson(Map<String, dynamic> j) {
    final t = j['target'] is Map ? Map<String, dynamic>.from(j['target'] as Map) : const <String, dynamic>{};
    final author = t['author'] is Map ? Map<String, dynamic>.from(t['author'] as Map) : const <String, dynamic>{};
    return ContentReport(
      id: j['id'] as String,
      kind: ReportKind.values.firstWhere((k) => k.wire == j['kind'], orElse: () => ReportKind.reply),
      reason: ReportReason.values.firstWhere((r) => r.name == j['reason'], orElse: () => ReportReason.other),
      note: j['note'] as String?,
      createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
      topicId: t['topic_id'] as String?,
      body: t['body'] as String?,
      removed: t['removed'] == true,
      authorName: (author['display_name'] ?? t['display_name']) as String?,
    );
  }

  final String id;
  final ReportKind kind;
  final ReportReason reason;
  final String? note;
  final int createdAt;

  /// A reply's topic, text and whether it has since been deleted.
  final String? topicId;
  final String? body;
  final bool removed;

  /// Who wrote the reply, or the reported person.
  final String? authorName;
}

class SafetyRepository {
  SafetyRepository(this._api);
  final ApiClient _api;

  Future<List<BlockedUser>> blocks() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/blocks');
    return [
      for (final r in (res.data?['results'] as List<dynamic>? ?? const [])) BlockedUser.fromJson(Map<String, dynamic>.from(r as Map)),
    ];
  });

  Future<void> block(String userId) => apiCall(() => _api.dio.post<void>('/me/blocks', data: {'user_id': userId}));

  Future<void> unblock(String userId) => apiCall(() => _api.dio.delete<void>('/me/blocks/$userId'));

  /// A question needs its [courseId] (Q&A lives in the course's live channel).
  Future<void> report({required ReportKind kind, required String targetId, String? courseId, required ReportReason reason, String? note}) =>
      apiCall(
        () => _api.dio.post<void>(
          '/reports',
          data: {
            'kind': kind.wire,
            'target_id': targetId,
            'course_id': ?courseId,
            'reason': reason.name,
            if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
          },
        ),
      );

  Future<List<ContentReport>> courseReports(String courseId) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$courseId/reports');
    return [
      for (final r in (res.data?['results'] as List<dynamic>? ?? const [])) ContentReport.fromJson(Map<String, dynamic>.from(r as Map)),
    ];
  });

  Future<void> resolve(String courseId, String reportId) =>
      apiCall(() => _api.dio.post<void>('/courses/$courseId/reports/$reportId/resolve', data: const <String, Object?>{}));
}

final safetyRepositoryProvider = Provider((ref) => SafetyRepository(ref.watch(apiClientProvider)));

/// Read when the list is opened, not before.
final blockedUsersProvider = FutureProvider.autoDispose<List<BlockedUser>>((ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return ref.watch(safetyRepositoryProvider).blocks();
}, retry: noRetry);

final courseReportsProvider = FutureProvider.autoDispose.family<List<ContentReport>, String>(
  (ref, courseId) => ref.watch(safetyRepositoryProvider).courseReports(courseId),
  retry: noRetry,
);
