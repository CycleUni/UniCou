import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' show idempotentCreateOptions;
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';
import 'assignment_models.dart';

/// Assignment endpoints (SDD §9.2 作業; T-HW-01, S-HW-01).
class AssignmentsRepository {
  AssignmentsRepository(this._api);
  final ApiClient _api;

  /// Every assignment of the course in one answer (staff: drafts too; students: published / closed with
  /// their own submission).
  Future<List<Assignment>> list(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/assignments');
    return Page.fromJson(res.data!, Assignment.fromJson).items;
  });

  Future<Assignment> create(String cid, AssignmentDraft d, {required bool publish}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/assignments',
      data: {
        'title': d.title.trim(),
        'body': d.body,
        'due_at': d.dueAt,
        'status': publish ? 'published' : 'draft',
        'attachment_ids': d.attachmentIds,
        'max_score': d.maxScore,
      },
      options: idempotentCreateOptions(),
    );
    return Assignment.fromJson(res.data!);
  });

  /// Optimistic update on `rev`; a stale one answers 409 `common.errConflict`.
  Future<Assignment> update(String hid, {required int rev, AssignmentDraft? draft, String? status, bool? scoresReleased}) =>
      apiCall(() async {
        final res = await _api.dio.patch<Map<String, dynamic>>(
          '/assignments/$hid',
          data: {
            'rev': rev,
            if (draft != null) ...{
              'title': draft.title.trim(),
              'body': draft.body,
              'due_at': draft.dueAt,
              'attachment_ids': draft.attachmentIds,
              'max_score': draft.maxScore,
            },
            'status': ?status,
            'scores_released': ?scoresReleased,
          },
        );
        return Assignment.fromJson(res.data!);
      });

  /// Staff: keep the submitted files another year (409 `hw.errKeepMax` at the longest time, `hw.errFilesExpired` once removed).
  Future<void> keepFiles(String hid) => apiCall(() => _api.dio.post<void>('/assignments/$hid/keep-files'));

  Future<void> delete(String hid) => apiCall(() => _api.dio.delete<void>('/assignments/$hid'));

  /// S-HW-01: PUT hands in these files as the whole submission (it replaces the previous set); past the deadline
  /// 403 `hw.errPastDue`.
  Future<MySubmission> submit(String hid, List<String> fileIds) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/assignments/$hid/my-submission', data: {'file_ids': fileIds});
    final d = res.data!;
    return MySubmission(
      fileId: d['file_id'] as String,
      version: (d['version'] as num?)?.toInt() ?? 1,
      submittedAt: DateTime.now().millisecondsSinceEpoch,
    );
  });

  Future<Page<SubmissionRow>> submissions(String hid, {String? cursor}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/assignments/$hid/submissions',
      queryParameters: {'limit': 100, 'cursor': ?cursor},
    );
    return Page.fromJson(res.data!, SubmissionRow.fromJson);
  });

  /// T-HW-03: score (needs full marks; null = none) and feedback for one student's submission; staff may change it.
  /// Neither a score nor feedback clears the grade (`graded_at` null).
  Future<({double? score, String feedback, int? gradedAt})> grade(
    String hid,
    String uid, {
    required double? score,
    required String feedback,
  }) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/assignments/$hid/submissions/$uid/grade',
      data: {'score': score, 'feedback': feedback.trim()},
    );
    final d = res.data!;
    return (score: (d['score'] as num?)?.toDouble(), feedback: d['feedback'] as String? ?? '', gradedAt: (d['graded_at'] as num?)?.toInt());
  });

  // ── 回饋先行 (SDD §22.61) ──

  Future<RevealOverview> revealOverview(String hid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/assignments/$hid/feedback-first');
    return RevealOverview.fromJson(res.data!);
  });

  /// Switch on, or change the deadline (epoch ms, at most 60 days ahead).
  Future<RevealOverview> setReveal(String hid, {required int until, required bool allowRevision}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/assignments/$hid/feedback-first',
      data: {'until': until, 'allow_revision': allowRevision},
    );
    return RevealOverview.fromJson(res.data!);
  });

  /// Back to the ordinary release switch; responses are kept.
  Future<void> removeReveal(String hid) => apiCall(() => _api.dio.delete<void>('/assignments/$hid/feedback-first'));

  /// Push the students who have not answered yet (once per six hours); answers how many were waiting.
  Future<int> remindReveal(String hid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/assignments/$hid/feedback-first/remind');
    return (res.data!['students'] as num?)?.toInt() ?? 0;
  });

  /// The teacher's decision on one response: `accepted` or `rejected`.
  Future<void> resolveReveal(String hid, String uid, String result) =>
      apiCall(() => _api.dio.put<Map<String, dynamic>>('/assignments/$hid/feedback-first/replies/$uid', data: {'result': result}));

  /// The student opens the feedback (the first time is recorded).
  Future<RevealView> openFeedback(String hid) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/assignments/$hid/my-feedback/open');
    return RevealView.fromJson(res.data!);
  });

  /// The one response: a line of the feedback, plus a note or a revised file.
  Future<RevealView> respondToFeedback(String hid, {required String point, required String note, String? fileId}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/assignments/$hid/my-feedback/response',
      data: {'point': point, 'note': note.trim(), 'file_id': ?fileId},
    );
    return RevealView.fromJson(res.data!);
  });
}

final assignmentsRepositoryProvider = Provider<AssignmentsRepository>((ref) => AssignmentsRepository(ref.watch(apiClientProvider)));

final assignmentsProvider = FutureProvider.autoDispose.family<List<Assignment>, String>(
  (ref, cid) => ref.watch(assignmentsRepositoryProvider).list(cid),
  retry: noRetry,
);
