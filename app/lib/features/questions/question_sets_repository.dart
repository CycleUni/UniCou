import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart';
import '../../core/network/providers.dart';
import '../activities/media_image.dart' show rememberMediaUrls;
import '../activities/question_import.dart' show PickedSheet;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart' show coursesProvider;
import 'question_set_models.dart';

/// The person's own question sets (SDD §22.72).
class QuestionSetsRepository {
  QuestionSetsRepository(this._api);
  final ApiClient _api;

  static const _base = '/me/question-sets';

  Future<List<QuestionSetSummary>> list() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(_base);
    return [
      for (final s in (res.data?['sets'] as List<dynamic>? ?? const [])) QuestionSetSummary.fromJson((s as Map).cast<String, dynamic>()),
    ];
  });

  Future<QuestionSet> get(String id) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('$_base/$id');
    return QuestionSet.fromJson(res.data!);
  });

  /// An empty set to fill in by hand.
  Future<QuestionSetSummary> create(String title, {required String idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(_base, data: {'title': title}, options: idempotentCreateOptions(idempotencyKey));
    return QuestionSetSummary.fromJson(res.data!);
  });

  /// A set from a file (sent as it is; the server reads it). [idempotencyKey] stands for this file, title and choice.
  Future<({QuestionSetSummary set, int skipped})> import(
    PickedSheet f, {
    required String title,
    required String idempotencyKey,
    bool skipInvalid = false,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      _base,
      queryParameters: {'title': title, if (skipInvalid) 'skip_invalid': '1'},
      data: f.bytes,
      options: idempotentCreateOptions(idempotencyKey).copyWith(contentType: f.mime),
    );
    return (set: QuestionSetSummary.fromJson(res.data!), skipped: (res.data!['skipped'] as num?)?.toInt() ?? 0);
  });

  /// [items] replaces every question; the answer carries them back only then. Another [rev] on the server: 409.
  Future<({QuestionSetSummary meta, List<SetItem>? items})> update(String id, {required int rev, String? title, List<SetItem>? items}) =>
      apiCall(() async {
        final res = await _api.dio.patch<Map<String, dynamic>>(
          '$_base/$id',
          data: {
            'rev': rev,
            'title': ?title,
            if (items != null) 'items': [for (final i in items) i.toJson()],
          },
        );
        final d = res.data!;
        return (meta: QuestionSetSummary.fromJson(d), items: d['items'] is List ? QuestionSet.itemsFromJson(d['items']) : null);
      });

  Future<void> delete(String id) => apiCall(() => _api.dio.delete<void>('$_base/$id'));

  /// The results of every question at once, after a practice session.
  /// [rounds] go into the history, each once however often it is sent.
  Future<void> saveProgress(String id, SetProgress progress, List<PracticeRound> rounds) => apiCall(
    () => _api.dio.put<void>(
      '$_base/$id/progress',
      data: {
        'items': {for (final e in progress.entries) e.key: e.value.toJson()},
        // As many as the server takes: the newest.
        'sessions': [for (final r in rounds.skip(rounds.length > 20 ? rounds.length - 20 : 0)) r.toJson()],
      },
    ),
  );

  /// Turns the share link on and returns its token (SDD §22.82): the one it has, or with [renew] a new one that ends it.
  Future<String> share(String id, {bool renew = false}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('$_base/$id/share', data: {'renew': renew});
    return res.data!['token'] as String;
  });

  Future<void> unshare(String id) => apiCall(() => _api.dio.delete<void>('$_base/$id/share'));

  /// The token goes in the body, so no address holds it.
  Future<SharedSet> openShared(String token) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/shared-question-sets/open', data: {'token': token});
    return SharedSet.fromJson(res.data!);
  });

  /// A copy among the person's own sets.
  Future<QuestionSetSummary> saveShared(String token, {required String idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/shared-question-sets/save',
      data: {'token': token},
      options: idempotentCreateOptions(idempotencyKey),
    );
    return QuestionSetSummary.fromJson(res.data!);
  });

  Future<AddToCourseResult> addToCourse(
    String id, {
    required String courseId,
    required List<String> itemIds,
    required String status,
    required String idempotencyKey,
    String? folderId,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '$_base/$id/add-to-course',
      data: {'course_id': courseId, 'item_ids': itemIds, 'folder_id': ?folderId, 'status': status},
      options: Options(extra: {'idempotencyKey': idempotencyKey}),
    );
    return AddToCourseResult.fromJson(res.data!);
  });
}

final questionSetsRepositoryProvider = Provider<QuestionSetsRepository>((ref) => QuestionSetsRepository(ref.watch(apiClientProvider)));

void _perAccount(Ref ref) => ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));

/// The list, newest change first. Kept while the page is; own changes are applied here instead of reading it again.
final questionSetsProvider = AsyncNotifierProvider.autoDispose<QuestionSetsNotifier, List<QuestionSetSummary>>(
  QuestionSetsNotifier.new,
  retry: noRetry,
);

class QuestionSetsNotifier extends AsyncNotifier<List<QuestionSetSummary>> {
  @override
  Future<List<QuestionSetSummary>> build() {
    _perAccount(ref);
    return ref.watch(questionSetsRepositoryProvider).list();
  }

  /// A set made or changed here: it goes to the top.
  void put(QuestionSetSummary s) => _change(
    (all) => [
      s,
      for (final x in all)
        if (x.id != s.id) x,
    ],
  );

  void drop(String id) => _change(
    (all) => [
      for (final x in all)
        if (x.id != id) x,
    ],
  );

  void _change(List<QuestionSetSummary> Function(List<QuestionSetSummary>) f) {
    final all = state.value;
    if (all != null) state = AsyncData(f(all));
  }
}

/// One set with its questions and results.
final questionSetProvider = AsyncNotifierProvider.autoDispose.family<QuestionSetNotifier, QuestionSet, String>(
  QuestionSetNotifier.new,
  retry: noRetry,
);

class QuestionSetNotifier extends AsyncNotifier<QuestionSet> {
  QuestionSetNotifier(this.id);
  final String id;

  QuestionSetsRepository get _repo => ref.read(questionSetsRepositoryProvider);

  @override
  Future<QuestionSet> build() async {
    _perAccount(ref);
    final set = await ref.watch(questionSetsRepositoryProvider).get(id);
    if (ref.mounted) rememberMediaUrls(ref, set.pictures);
    // Opening a set keeps it: a list that says it is about to be removed is read again.
    if (ref.mounted && ref.read(questionSetsProvider.exists)) {
      if (ref.read(questionSetsProvider).value?.any((s) => s.id == id && s.clearAt != null) ?? false) {
        ref.invalidate(questionSetsProvider);
      }
    }
    return set;
  }

  Future<void> rename(String title) => _update(title: title);

  /// [change] edits the questions as they are now. After a 409 the page reads the set again ([reload]) and the person
  /// saves again, so the change is applied to the latest questions and nobody's edit is overwritten unseen.
  Future<void> edit(List<SetItem> Function(List<SetItem> items) change) => _update(items: change(state.requireValue.items));

  Future<void> _update({String? title, List<SetItem>? items}) async {
    final before = state.requireValue;
    final r = await _repo.update(id, rev: before.meta.rev, title: title, items: items);
    if (!ref.mounted) return;
    state = AsyncData((state.value ?? before).copyWith(meta: r.meta, items: r.items));
    _listed((l) => l.put(r.meta));
  }

  /// Turns the share link on, or replaces it.
  Future<void> share({bool renew = false}) async => _shared(await _repo.share(id, renew: renew));

  Future<void> unshare() async {
    await _repo.unshare(id);
    _shared(null);
  }

  void _shared(String? token) {
    if (!ref.mounted) return;
    final s = state.value;
    if (s != null) state = AsyncData(s.withShare(token));
  }

  /// Reads the set again, keeping the old one on screen meanwhile.
  Future<void> reload() async {
    final fresh = await _repo.get(id);
    if (!ref.mounted) return;
    rememberMediaUrls(ref, fresh.pictures);
    state = AsyncData(fresh);
    _listed((l) => l.put(fresh.meta));
  }

  /// The results as shown now, with the ones still on their way; null when the set is no longer on screen.
  SetProgress? get progress => ref.mounted ? state.value?.progress : null;

  /// Results of a session, before they are sent: a session started meanwhile builds on them.
  void showProgress(SetProgress progress, List<PracticeRound> rounds) {
    if (!ref.mounted) return;
    final s = state.value;
    if (s != null) state = AsyncData(s.copyWith(progress: progress, history: mergeHistory(s.history, rounds)));
  }

  /// The list under this page, only if it is loaded (never loaded for this).
  void _listed(void Function(QuestionSetsNotifier) f) {
    if (ref.read(questionSetsProvider.exists)) f(ref.read(questionSetsProvider.notifier));
  }
}

/// What a share link shows. Asked once per visit; not retried by itself.
final sharedSetProvider = FutureProvider.autoDispose.family<SharedSet, String>((ref, token) async {
  _perAccount(ref);
  final set = await ref.watch(questionSetsRepositoryProvider).openShared(token);
  if (ref.mounted) rememberMediaUrls(ref, set.pictures);
  return set;
}, retry: noRetry);

/// Active courses the person teaches (owner or assistant), where questions of a set can go. Read from the course list,
/// which is kept for the whole session.
final staffCoursesProvider = Provider.autoDispose<List<CourseSummary>>(
  (ref) => [
    for (final c in ref.watch(coursesProvider).value ?? const <CourseSummary>[])
      if (c.role.isStaff && c.archivedAt == null) c,
  ],
);
