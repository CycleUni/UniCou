import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/time/clock.dart';
import '../courses/course_models.dart' show CourseSummary;
import '../courses/courses_repository.dart' show broughtCoursesProvider, coursesProvider;
import '../notifications/notifications_repository.dart';
import 'home_hints.dart';
import 'home_models.dart';

class HomeRepository {
  HomeRepository(this._api, this._clock);
  final ApiClient _api;
  final DateTime Function() _clock;

  /// [courses]: the course list comes along (one request, not two).
  Future<HomeSummary> get({bool courses = false}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/home', queryParameters: courses ? const {'courses': '1'} : null);
    return HomeSummary.fromJson(res.data ?? const {}, receivedAt: _clock().millisecondsSinceEpoch);
  });
}

final homeRepositoryProvider = Provider<HomeRepository>((ref) => HomeRepository(ref.watch(apiClientProvider), ref.watch(clockProvider)));

/// Home summary of the signed-in user; a different user (sign-out, sign-in) starts from scratch.
/// How many announcement rows Home keeps when a live hint adds one (the server lists at most HOME_LIST_MAX).
const homeAnnouncementsMax = 20;

final homeProvider = AsyncNotifierProvider<HomeController, HomeSummary>(HomeController.new, retry: noRetry);

class HomeController extends AsyncNotifier<HomeSummary> {
  @override
  Future<HomeSummary> build() async {
    final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    return _read(userId, ref.watch(homeRepositoryProvider));
  }

  /// Reads Home again while it keeps showing what it has (a reconnect of its channel). Throws when it could not be read.
  Future<void> reread() async {
    if (state.isLoading) {
      await future;
      return;
    }
    final auth = ref.read(authStateProvider);
    final summary = await _read(auth is SignedIn ? auth.userId : null, ref.read(homeRepositoryProvider));
    if (!ref.mounted) return;
    // Something asked for Home meanwhile (another account, a change made here): that read is the newer one.
    if (state.isLoading) {
      await future;
      return;
    }
    state = AsyncData(summary);
  }

  Future<HomeSummary> _read(String? userId, HomeRepository repo) async {
    // Captured before the fetch: a live frame landing meanwhile is newer than this answer and
    // must not be undone by its `has_unread` (see HasUnreadNotifications.seedFromHome).
    final dot = ref.read(hasUnreadNotificationsProvider(userId).notifier);
    final dotGeneration = dot.generation;
    // ignore: deprecated_member_use
    final courses = userId != null && !ref.exists(coursesProvider);
    final answer = repo.get(courses: courses);
    final brought = ref.read(broughtCoursesProvider);
    if (courses) brought.expect(userId, answer.then<List<CourseSummary>?>((s) => s.courses, onError: (Object _) => null));
    final summary = await answer;
    if (ref.mounted) {
      // ignore: deprecated_member_use
      if (summary.courses != null && !ref.exists(coursesProvider)) brought.place(ref);
      // The one reconcile of the course list's badges: the server's unread announcements per course.
      ref.read(courseNewProvider.notifier).reconcile(summary.courseUnread);
      // The bell's dot rides on this answer, so Home asks for no unread count of its own.
      dot.seedFromHome(summary.hasUnread, sinceGeneration: dotGeneration);
    }
    return summary;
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
