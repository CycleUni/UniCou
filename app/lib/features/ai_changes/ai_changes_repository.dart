import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import 'ai_change.dart';

class AiChangesRepository {
  AiChangesRepository(this._api);
  final ApiClient _api;

  /// Of a course, or without one the person's own things; newest first.
  Future<List<AiChange>> list(String? courseId) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/ai-changes', queryParameters: {'course_id': ?courseId});
    return [for (final r in (res.data?['results'] as List<dynamic>? ?? const [])) AiChange.fromJson(Map<String, dynamic>.from(r as Map))];
  });

  /// Closes the notice of one kind of thing, up to the newest change that was shown.
  Future<void> dismiss(String? courseId, String target, int until) =>
      apiCall(() => _api.dio.put<void>('/ai-changes/dismissals', data: {'course_id': courseId, 'target': target, 'until': until}));

  Future<void> undo(String id) => apiCall(() => _api.dio.post<void>('/ai-changes/$id/undo'));
}

final aiChangesRepositoryProvider = Provider((ref) => AiChangesRepository(ref.watch(apiClientProvider)));

/// What AI tools changed in a course (by its id), or in the person's own things (null). Nothing is asked until a page that shows it
/// calls [ensure]; a course is asked about once, for as long as its frame is open. Never an error: without an answer there is
/// nothing to tell.
class AiChangesNotifier extends Notifier<List<AiChange>> {
  AiChangesNotifier(this.courseId);
  final String? courseId;

  /// The person's own things have no page that stays open: opening one after this long asks again.
  static const _staleAfter = Duration(minutes: 10);

  DateTime? _askedAt;

  /// The newest read; an older one that answers late is dropped.
  int _read = 0;

  @override
  List<AiChange> build() {
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    if (courseId == null) ref.keepAlive();
    _askedAt = null;
    _read++;
    return const [];
  }

  Future<void> ensure() async {
    final at = _askedAt;
    if (at != null && (courseId != null || DateTime.now().difference(at) < _staleAfter)) return;
    await _load();
  }

  /// Pull to refresh: again, unless no page here has shown it yet.
  Future<void> refresh() async {
    if (_askedAt != null) await _load();
  }

  Future<void> _load() async {
    _askedAt = DateTime.now();
    final read = ++_read;
    try {
      final found = await ref.read(aiChangesRepositoryProvider).list(courseId);
      if (ref.mounted && read == _read) state = found;
    } on Object {
      // The notice is an extra: the page works without it.
    }
  }

  /// Closes the notice holding [shown]: one request for each kind of thing. Throws when one was refused; the others stay closed.
  Future<void> dismiss(List<AiChange> shown) async {
    final until = <String, int>{};
    for (final c in shown) {
      if (!c.dismissed && c.createdAt > (until[c.target] ?? 0)) until[c.target] = c.createdAt;
    }
    for (final MapEntry(key: target, value: at) in until.entries) {
      await ref.read(aiChangesRepositoryProvider).dismiss(courseId, target, at);
      if (!ref.mounted) return;
      state = [for (final c in state) c.target == target && c.createdAt <= at ? c.copyWith(dismissed: true) : c];
    }
  }

  /// Takes [change] back and tells the pages that show it ([listenAiUndone]). When it was refused the list is read again: it is
  /// not as it was shown.
  Future<void> undo(AiChange change) async {
    try {
      await ref.read(aiChangesRepositoryProvider).undo(change.id);
    } on AppError catch (e) {
      if (ref.mounted && (e.status == 404 || e.status == 409)) unawaited(_load());
      rethrow;
    }
    if (!ref.mounted) return;
    state = [for (final c in state) c.id == change.id ? c.copyWith(undone: true) : c];
    ref.read(aiUndoneProvider(courseId).notifier).tell(change.target);
    unawaited(_load());
  }
}

final aiChangesProvider = NotifierProvider.autoDispose.family<AiChangesNotifier, List<AiChange>, String?>(AiChangesNotifier.new);

/// The last change taken back: its kind, and a count so that two of one kind are two.
class AiUndone extends Notifier<(int, String)> {
  @override
  (int, String) build() => (0, '');

  void tell(String target) => state = (state.$1 + 1, target);
}

final aiUndoneProvider = NotifierProvider.family<AiUndone, (int, String), String?>((_) => AiUndone());

/// From `build()` of a page that keeps its own list: [reload] runs after a change of one of [targets] was taken back.
void listenAiUndone(WidgetRef ref, String? courseId, Set<String> targets, void Function() reload) =>
    ref.listen(aiUndoneProvider(courseId), (_, u) {
      if (targets.contains(u.$2)) reload();
    });

/// The newest change of each thing still standing, by `target:id` (`target:parent/id` for a row inside another): what carries the "AI" mark, whether or not the notice was closed.
final aiMarksProvider = Provider.autoDispose.family<Map<String, AiChange>, String?>((ref, courseId) {
  final marks = <String, AiChange>{};
  for (final c in ref.watch(aiChangesProvider(courseId))) {
    if (c.undone || c.action == 'delete' || c.targetId == null) continue;
    marks.putIfAbsent('${c.target}:${[?c.parentId, c.targetId].join('/')}', () => c);
    // A question asked on the spot, or one opened or closed, is an activity too.
    if (c.target == 'live') marks.putIfAbsent('activity:${c.targetId}', () => c);
  }
  return marks;
});
