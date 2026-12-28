import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' show idempotentCreateOptions;
import '../../core/network/providers.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../../shared/paging/paged.dart';
import 'assignment_live.dart';
import 'assignment_models.dart';

/// Assignment endpoints (SDD §9.2 assignments; T-HW-01, S-HW-01).
class AssignmentsRepository {
  AssignmentsRepository(this._api);
  final ApiClient _api;

  /// Every assignment of the course in one answer (staff: drafts too; students: published / closed with
  /// their own submission).
  Future<List<Assignment>> list(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/assignments');
    return Page.fromJson(res.data!, Assignment.fromJson).items;
  });

  /// [idempotencyKey]: the editor form's key (D30), reused on a manual retry so it cannot create twice.
  Future<Assignment> create(String cid, AssignmentDraft d, {required bool publish, String? idempotencyKey}) => apiCall(() async {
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
      options: idempotentCreateOptions(idempotencyKey),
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

  /// S-HW-01: PUT hands in these files and links as the whole submission (it replaces the previous set); past the deadline
  /// 403 `hw.errPastDue`.
  Future<MySubmission> submit(String hid, List<String> fileIds, {List<String> links = const []}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/assignments/$hid/my-submission',
      data: {'file_ids': fileIds, if (links.isNotEmpty) 'links': links},
    );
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
  /// Neither a score nor feedback clears the grade (`graded_at` null). [version] is the hand-in that was graded: 409
  /// `common.errConflict` when the student has replaced it since (null: the list did not say which).
  Future<({double? score, String feedback, int? gradedAt})> grade(
    String hid,
    String uid, {
    required double? score,
    required String feedback,
    int? version,
  }) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/assignments/$hid/submissions/$uid/grade',
      data: {'score': score, 'feedback': feedback.trim(), 'version': ?version},
    );
    final d = res.data!;
    return (score: (d['score'] as num?)?.toDouble(), feedback: d['feedback'] as String? ?? '', gradedAt: (d['graded_at'] as num?)?.toInt());
  });

  // ── Feedback first (SDD §22.61) ──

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

/// The course's assignments, kept current by the socket (docs/02-SDD.md 9.4.3) for as long as it is watched: an edit or a delete is
/// applied in place, a new one waits in [assignmentsIncomingProvider] for the reader to ask for it (the list never moves under a
/// finger), and what only a read can say (a row too big to push, a change to full marks or released scores, which alter the
/// student's own row) is one read of the list after a random 0..2 s. A reconnect reads once more: nothing is replayed.
final assignmentsProvider = AsyncNotifierProvider.autoDispose.family<AssignmentsNotifier, List<Assignment>, String>(
  AssignmentsNotifier.new,
  retry: noRetry,
);

class AssignmentsNotifier extends AsyncNotifier<List<Assignment>> {
  AssignmentsNotifier(this.courseId);
  final String courseId;

  @override
  Future<List<Assignment>> build() async {
    final sub = ref
        .read(liveProvider(courseId).notifier)
        .events
        .map(ContentEvent.parse)
        .where((e) => e != null && e.type == 'assignment.changed' && (e.courseId.isEmpty || e.courseId == courseId))
        .cast<ContentEvent>()
        .listen(_onEvent);
    ref.onDispose(sub.cancel);
    ref.listen(liveProvider(courseId).select((s) => s.reconnectRevision), (prev, next) {
      if (prev != null && next != prev) spreadFetch(_read);
    });
    listenCourseChangedRef(ref, courseId, 'assignments', _read);
    ref.watch(assignmentsRepositoryProvider);
    return _list();
  }

  /// The viewer's own new assignment is not in the list: made on this device the list is read right after, on another one it is
  /// read on the way back to the list.
  bool missedOwn = false;

  Future<List<Assignment>> _list() {
    missedOwn = false;
    return ref.read(hintLedgerProvider((courseId, 'assignments'))).during(() => ref.read(assignmentsRepositoryProvider).list(courseId));
  }

  void _onEvent(ContentEvent e) {
    final cur = state.value;
    if (cur == null) return;
    final fold = foldAssignments(cur, e);
    final incoming = ref.read(assignmentsIncomingProvider(courseId).notifier);
    if (e.op == 'delete') incoming.drop(e.id);
    if (!identical(fold.items, cur)) state = AsyncData(fold.items);
    // The writer's own page reloads after saving: no chip for what they just made.
    final me = ref.read(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    if (e.op == 'create' && e.authorId != null && e.authorId == me) {
      missedOwn = !cur.any((x) => x.id == e.id);
      return;
    }
    final add = fold.incoming;
    if (add != null) incoming.offer(add);
    if (fold.fetchId != null) {
      if (e.op == 'create') {
        incoming.markStale();
      } else {
        // One write may send this event and a hint: they share the read (the key [listenCourseChangedRef] uses).
        spreadChanged(courseReadKey(courseId, 'assignments', ref), _read);
      }
    }
  }

  /// The chip was pressed: the new assignments go in at their place (by deadline, as the server orders them) and the list reads again
  /// when one came without its content.
  Future<void> showIncoming() async {
    final inc = ref.read(assignmentsIncomingProvider(courseId).notifier);
    final taken = inc.take();
    if (taken.stale) return _read();
    final cur = state.value;
    if (cur == null) return;
    final merged = [...cur];
    for (final a in taken.items) {
      if (!merged.any((x) => x.id == a.id)) merged.add(a);
    }
    merged.sort((a, b) => (a.dueAt ?? 1 << 62).compareTo(b.dueAt ?? 1 << 62));
    state = AsyncData(merged);
  }

  /// Optimistic in-place patch (publish / close / release): no whole-list re-read. The server
  /// copy replaces the row on success; [restore] puts the previous row back on failure.
  void patch(Assignment a) {
    final cur = state.value;
    if (cur == null) return;
    state = AsyncData([for (final x in cur) x.id == a.id ? a.withViewerOf(x) : x]);
  }

  void remove(String id) {
    final cur = state.value;
    if (cur == null) return;
    state = AsyncData([
      for (final x in cur)
        if (x.id != id) x,
    ]);
  }

  void restore(Assignment a) {
    final cur = state.value;
    if (cur == null || cur.any((x) => x.id == a.id)) return;
    state = AsyncData([...cur, a]..sort((x, y) => (x.dueAt ?? 1 << 62).compareTo(y.dueAt ?? 1 << 62)));
  }

  Future<void> _read() async {
    try {
      final l = await _list();
      if (!ref.mounted) return;
      state = AsyncData(l);
      ref.read(assignmentsIncomingProvider(courseId).notifier).take();
    } on Object {
      // Kept as it was; a pull to refresh reads again.
    }
  }
}

/// New assignments pushed while the list is open, waiting for the reader (the "N new" chip).
class AssignmentsIncoming {
  const AssignmentsIncoming({this.items = const [], this.stale = false});
  final List<Assignment> items;

  /// One came without its content: pressing the chip reads the list.
  final bool stale;

  int get count => items.length + (stale ? 1 : 0);
}

final assignmentsIncomingProvider = NotifierProvider.autoDispose.family<AssignmentsIncomingNotifier, AssignmentsIncoming, String>(
  AssignmentsIncomingNotifier.new,
);

class AssignmentsIncomingNotifier extends Notifier<AssignmentsIncoming> {
  AssignmentsIncomingNotifier(this.courseId);
  final String courseId;

  @override
  AssignmentsIncoming build() => const AssignmentsIncoming();

  void offer(Assignment a) {
    if (state.items.any((x) => x.id == a.id)) return;
    state = AssignmentsIncoming(items: [...state.items, a], stale: state.stale);
  }

  void markStale() => state = AssignmentsIncoming(items: state.items, stale: true);

  void drop(String id) {
    if (!state.items.any((x) => x.id == id)) return;
    state = AssignmentsIncoming(items: [...state.items]..removeWhere((x) => x.id == id), stale: state.stale);
  }

  AssignmentsIncoming take() {
    final s = state;
    state = const AssignmentsIncoming();
    return s;
  }
}
