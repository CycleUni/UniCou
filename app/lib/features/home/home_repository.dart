import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/account_provider.dart';
import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/storage/page_cache.dart';
import '../../core/time/clock.dart';
import '../courses/course_models.dart' show CourseSummary;
import '../courses/courses_repository.dart' show broughtCoursesProvider, coursesProvider, knownCoursesProvider;
import '../notifications/notifications_repository.dart';
import 'home_hints.dart';
import 'home_models.dart';
import 'home_today.dart' show allOnTaiwanTime;

class HomeRepository {
  HomeRepository(this._api, this._clock);
  final ApiClient _api;
  final DateTime Function() _clock;

  /// [courses]: the course list comes along (one request, not two). [onAnswer] gets the answer as it was sent, once it is known
  /// to be readable.
  Future<HomeSummary> get({bool courses = false, void Function(Map<String, dynamic> json)? onAnswer}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/home', queryParameters: courses ? const {'courses': '1'} : null);
    final summary = HomeSummary.fromJson(res.data ?? const {}, receivedAt: _clock().millisecondsSinceEpoch);
    if (res.data case final json?) onAnswer?.call(json);
    return summary;
  });
}

final homeRepositoryProvider = Provider<HomeRepository>((ref) => HomeRepository(ref.watch(apiClientProvider), ref.watch(clockProvider)));

/// Home summary of the signed-in user; a different user (sign-out, sign-in) starts from scratch.
/// How many announcement rows Home keeps when a live hint adds one (the server lists at most HOME_LIST_MAX).
const homeAnnouncementsMax = 20;

/// Student check-ins, answers and exam hand-ins accepted by the server: kept with a sequence number so a
/// `GET /me/home` that started before an action cannot undo `done: true` when it lands afterwards.
class _HomeDoneLedger {
  int _seq = 0;
  final Map<(String, String), int> _done = {};

  int get seq => _seq;

  void record(String kind, String id) => _done[(kind, id)] = ++_seq;

  HomeSummary applySince(HomeSummary summary, int sinceSeq) {
    var out = summary;
    for (final e in _done.entries) {
      if (e.value > sinceSeq) out = out.withLiveDone(kind: e.key.$1, id: e.key.$2);
    }
    return out;
  }

  void pruneUpTo(int sinceSeq) => _done.removeWhere((_, s) => s <= sinceSeq);
}

final _homeDoneProvider = Provider<_HomeDoneLedger>((ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return _HomeDoneLedger();
});

/// When Home was last read, for a return to the App ([HomeLive]).
final homeFreshnessProvider = Provider<PageFreshness<HomeSummary>>((ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return PageFreshness();
});

final homeProvider = AccountNotifierProvider<HomeController, HomeSummary>(HomeController.new, retry: noRetry);

class HomeController extends AsyncNotifier<HomeSummary> {
  @override
  Future<HomeSummary> build() async {
    final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    // Captured before the fetch: a live frame or accepted student action landing meanwhile is newer than
    // this answer and must not be undone by it (see HasUnreadNotifications.seedFromHome).
    final dot = ref.read(hasUnreadNotificationsProvider(userId).notifier);
    final dotGeneration = dot.generation;
    final done = ref.read(_homeDoneProvider);
    final doneSeq = done.seq;
    // ignore: deprecated_member_use
    final courses = userId != null && !ref.exists(coursesProvider);
    // Where today's classes are worked out here ([homeOnOwnClock]), they come from the course list: it must be as new as this answer.
    final known = ref.read(knownCoursesProvider);
    final nowMs = ref.read(clockProvider)().millisecondsSinceEpoch;
    final again = userId != null && !courses && known != null && !allOnTaiwanTime(known, nowMs);
    final cache = ref.read(pageCacheProvider);
    final askedAt = ref.read(clockProvider)();
    final freshness = ref.read(homeFreshnessProvider);
    // For the next start (`shownHomeProvider`): what the server said, without what is changed in place afterwards. Not for a read
    // that a newer one overtook.
    void keep(Map<String, dynamic> json) {
      if (userId == null || !ref.mounted) return;
      unawaited(cache.write(userId, CacheEntry.home, json));
      final list = json['courses'];
      if (list is! Map) return;
      // The course list may have been read by itself meanwhile, after something changed in it.
      final newer = cache.read(userId, CacheEntry.courses)?.savedAt.isAfter(askedAt) ?? false;
      if (!newer) unawaited(cache.write(userId, CacheEntry.courses, Map<String, dynamic>.from(list)));
    }

    final answer = ref.watch(homeRepositoryProvider).get(courses: courses || again, onAnswer: keep);
    // In place at once, not when it comes: a course joined meanwhile must be able to drop it.
    if (courses) {
      ref.read(broughtCoursesProvider)
        ..expect(userId, answer.then<List<CourseSummary>?>((s) => s.courses, onError: (Object _) => null))
        ..place(ref);
    }
    final summary = await freshness.read(ref, askedAt, () => answer);
    if (ref.mounted) {
      // The one reconcile of the course list's badges: the server's unread announcements per course.
      ref.read(courseNewProvider.notifier).reconcile(summary.courseUnread);
      if (summary.courses case final list? when again) ref.read(knownCoursesProvider.notifier).read(list);
      // The bell's dot rides on this answer, so Home asks for no unread count of its own.
      dot.seedFromHome(summary.hasUnread, sinceGeneration: dotGeneration);
      final settled = done.applySince(summary, doneSeq);
      done.pruneUpTo(doneSeq);
      return settled;
    }
    return summary;
  }

  /// Marks an open attendance sheet or activity as done locally after the server accepted the student's
  /// check-in, answer or exam hand-in (no request). Also kept across any in-flight Home read that started
  /// before the action.
  bool markLiveDone({required String kind, required String id}) {
    ref.read(_homeDoneProvider).record(kind, id);
    final current = state.value;
    if (current == null || state.isLoading) return false;
    final updated = current.withLiveDone(kind: kind, id: id);
    if (identical(updated, current)) return false;
    state = AsyncData(updated);
    return true;
  }

  /// A `home.hint` (SDD §9.4.1): applied to what Home already shows, no request. An announcement is one more unread (the newest
  /// row goes first, as unread ones sort first); a published assignment is a new to-do row; a new due date only changes a row
  /// Home already has (whether this student handed it in is not known here, so a row is never added for it). False = nothing to apply.
  bool applyHint(HomeHint h) {
    final current = state.value;
    if (current == null || state.isLoading) return false;
    switch ((h.kind, h.op)) {
      case ('announcement', 'create'):
        if (current.announcements.any((a) => a.id == h.id)) return false;
        final row = HomeAnnouncement(
          courseId: h.courseId,
          courseTitle: h.courseTitle,
          id: h.id,
          title: h.title,
          publishedAt: h.publishedAt ?? current.serverNow,
          isRead: false,
        );
        state = AsyncData(
          current.copyWith(
            announcements: [row, ...current.announcements].take(homeAnnouncementsMax).toList(),
            unreadCount: current.unreadCount + h.n,
          ),
        );
        return true;
      case ('assignment', 'create'):
        if (current.todo.any((t) => t.assignmentId == h.id)) return false;
        final row = HomeTodo(
          kind: 'submit',
          courseId: h.courseId,
          courseTitle: h.courseTitle,
          assignmentId: h.id,
          title: h.title,
          dueAt: h.dueAt,
        );
        state = AsyncData(current.copyWith(todo: _byDue([...current.todo, row])));
        return true;
      case ('assignment', 'due'):
        if (!current.todo.any((t) => t.assignmentId == h.id && !t.isReview)) return false;
        state = AsyncData(
          current.copyWith(
            todo: _byDue([
              for (final t in current.todo)
                if (t.assignmentId == h.id && !t.isReview) t.withDue(h.dueAt, h.title) else t,
            ]),
          ),
        );
        return true;
      default:
        return false;
    }
  }

  static List<HomeTodo> _byDue(List<HomeTodo> l) => l..sort((a, b) => (a.dueAt ?? 1 << 52).compareTo(b.dueAt ?? 1 << 52));

  /// A `home.changed` nudge that carries its row (`op: upsert` / `remove`, SDD §22.10): applied in place, no request.
  /// False when it cannot be (a bare nudge, nothing loaded yet, a row that does not parse): the caller re-reads.
  bool apply(Map<String, dynamic> nudge) {
    final current = state.value;
    if (current == null || state.isLoading) return false;
    switch (nudge['op']) {
      case 'upsert':
        final item = nudge['item'];
        if (item is! Map) return false;
        try {
          state = AsyncData(current.withLive(upsert: HomeLive.fromJson(Map<String, dynamic>.from(item))));
        } on Object {
          return false;
        }
        return true;
      case 'remove':
        final id = nudge['id'];
        if (id is! String) return false;
        state = AsyncData(current.withLive(removeId: id));
        return true;
      default:
        return false;
    }
  }
}
