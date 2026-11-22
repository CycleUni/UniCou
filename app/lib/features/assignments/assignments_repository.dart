import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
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
      },
    );
    return Assignment.fromJson(res.data!);
  });

  /// Optimistic update on `rev`; a stale one answers 409 `common.errConflict`.
  Future<Assignment> update(String hid, {required int rev, AssignmentDraft? draft, String? status}) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/assignments/$hid',
      data: {
        'rev': rev,
        if (draft != null) ...{
          'title': draft.title.trim(),
          'body': draft.body,
          'due_at': draft.dueAt,
          'attachment_ids': draft.attachmentIds,
        },
        'status': ?status,
      },
    );
    return Assignment.fromJson(res.data!);
  });

  Future<void> delete(String hid) => apiCall(() => _api.dio.delete<void>('/assignments/$hid'));

  /// S-HW-01: PUT replaces the previous file (only the last is kept); past the deadline 403 `hw.errPastDue`.
  Future<MySubmission> submit(String hid, String fileId) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/assignments/$hid/my-submission', data: {'file_id': fileId});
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
}

final assignmentsRepositoryProvider = Provider<AssignmentsRepository>((ref) => AssignmentsRepository(ref.watch(apiClientProvider)));

final assignmentsProvider = FutureProvider.autoDispose.family<List<Assignment>, String>(
  (ref, cid) => ref.watch(assignmentsRepositoryProvider).list(cid),
  retry: noRetry,
);
