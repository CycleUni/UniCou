import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import 'notification_models.dart';

/// The notification center's API. The unread state is a plain dot, never a count: the bell only
/// says whether something unread is waiting (`has_unread`, carried by `GET /me/home`).
class NotificationsRepository {
  NotificationsRepository(this._api);
  final ApiClient _api;

  /// Rows per page, sent explicitly; mirrors the server default
  /// (`POLICY.NOTIFICATIONS_PAGE_LIMIT_DEFAULT`, capped server-side at 100).
  static const pageSize = 30;

  /// One page, newest first. [read] and [courseId] combine; [cursor] continues the same query.
  Future<NotificationPage> list({String? cursor, String? courseId, NotificationReadFilter read = NotificationReadFilter.all}) =>
      apiCall(() async {
        final res = await _api.dio.get<Map<String, dynamic>>(
          '/notifications',
          queryParameters: {'read': read.wire, 'limit': pageSize, 'course_id': ?courseId, 'cursor': ?cursor},
        );
        return NotificationPage.fromJson(res.data);
      });

  Future<void> markRead(String id) => apiCall(() async {
    await _api.dio.post<void>('/notifications/$id/read', data: const <String, Object?>{});
  });

  Future<void> markAllRead() => apiCall(() async {
    await _api.dio.post<void>('/notifications/read-all', data: const <String, Object?>{});
  });

  /// The master push switch of the account (`push_enabled`); on until the server says otherwise.
  Future<bool> pushEnabled() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/notifications/preferences');
    return res.data?['push_enabled'] as bool? ?? true;
  });

  Future<bool> setPushEnabled(bool enabled) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/notifications/preferences', data: {'push_enabled': enabled});
    return res.data?['push_enabled'] as bool? ?? enabled;
  });
}

final notificationsRepositoryProvider = Provider<NotificationsRepository>((ref) => NotificationsRepository(ref.watch(apiClientProvider)));

/// Whether [userId] has unread notifications: the dot on the home bell. Local state only — it
/// makes no request of its own. `GET /me/home` carries `has_unread` and seeds it on every Home
/// load ([HasUnreadNotifications.seedFromHome]); live frames and the notification center keep it
/// current in between. Keyed by user, so switching accounts never shows the previous account's
/// dot, and kept (not auto-disposed) so leaving and returning to Home does not lose it before
/// the next Home load seeds it again.
final hasUnreadNotificationsProvider = NotifierProvider.family<HasUnreadNotifications, bool, String?>(HasUnreadNotifications.new);

class HasUnreadNotifications extends Notifier<bool> {
  HasUnreadNotifications(this.userId);

  final String? userId;

  /// Bumped by every local update, so a Home answer whose fetch started before one cannot undo
  /// it (a push arriving while `GET /me/home` is in flight must keep the dot lit).
  int _generation = 0;

  /// The generation a Home fetch captures before it starts, handed back to [seedFromHome].
  int get generation => _generation;

  @override
  bool build() => false;

  /// The `has_unread` of a `GET /me/home` answer. Null (the field was absent) and an answer
  /// fetched across a newer local update ([sinceGeneration] no longer current) both leave the
  /// dot as it is; the next Home load or live frame settles it.
  void seedFromHome(bool? hasUnread, {required int sinceGeneration}) {
    if (userId == null || hasUnread == null || sinceGeneration != _generation) return;
    _generation++;
    state = hasUnread;
  }

  /// A push just arrived for this user: light the dot without a request.
  void markHasUnread() {
    if (userId == null) return;
    _generation++;
    state = true;
  }

  /// Everything was marked read: clear the dot without a request.
  void markAllRead() {
    if (userId == null) return;
    _generation++;
    state = false;
  }

  /// What the open notification center can see after one row was marked read: an unread row in
  /// hand lights the dot; none in hand clears it only when the whole list is loaded ([complete])
  /// — an unloaded page may still hold an unread one, and the next Home load settles that.
  void applyListState({required bool anyUnread, required bool complete}) {
    if (userId == null) return;
    if (anyUnread) {
      markHasUnread();
    } else if (complete) {
      markAllRead();
    }
  }
}

/// One live notification frame from the personal channel (`/me/live/ws`). The cache applies
/// it in place ([NotificationsCache.applyLive]), open page or not, with no re-read; the
/// unread dot follows from the cached rows. Nothing here is shown as a toast: a push lights
/// the dot and, on the open page, adds its row — in class or in an exam that is all it does.
sealed class NotificationLiveEvent {
  const NotificationLiveEvent();
}

/// `notification.created`: a new notification, already parsed as the list's row type.
final class NotificationCreatedEvent extends NotificationLiveEvent {
  const NotificationCreatedEvent(this.item);
  final AppNotification item;
}

/// `notification.read` for one notification (marked read on this or another device).
final class NotificationReadEvent extends NotificationLiveEvent {
  const NotificationReadEvent(this.id);
  final String id;
}

/// `notification.read` with `all`: everything was marked read.
final class NotificationAllReadEvent extends NotificationLiveEvent {
  const NotificationAllReadEvent();
}

/// The latest [NotificationLiveEvent], for anything besides the cache that reacts to a frame
/// as it arrives. Auto-disposed: with nobody listening, an emitted event is dropped rather
/// than replayed later (the cache already applied it, so a replay would only risk a
/// duplicate row). Each emit is a new instance, so two events of the same kind in a row
/// both reach the listener.
final notificationLiveEventsProvider = NotifierProvider.autoDispose<NotificationLiveEvents, NotificationLiveEvent?>(
  NotificationLiveEvents.new,
);

class NotificationLiveEvents extends Notifier<NotificationLiveEvent?> {
  @override
  NotificationLiveEvent? build() => null;

  void emit(NotificationLiveEvent event) => state = event;
}

/// One filter combination of the notification center: a read state and a course (null = every
/// course). The unfiltered combination is the canonical query every other view is a subset of.
typedef NotificationFilterKey = ({NotificationReadFilter read, String? courseId});

const NotificationFilterKey _canonicalKey = (read: NotificationReadFilter.all, courseId: null);

/// How far one filter combination has been read from the server: its cursor, whether its first
/// page has landed ([started]), and the last failure. [done] means the server has no more rows
/// for this combination, so the local rows matching it are all of them.
class NotificationQueryState {
  const NotificationQueryState({this.started = false, this.cursor, this.loading = false, this.error});

  final bool started;
  final String? cursor;
  final bool loading;
  final Object? error;

  bool get done => started && cursor == null;

  NotificationQueryState copyWith({
    bool? started,
    String? cursor,
    bool clearCursor = false,
    bool? loading,
    Object? error,
    bool clearError = false,
  }) => NotificationQueryState(
    started: started ?? this.started,
    cursor: clearCursor ? null : (cursor ?? this.cursor),
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
  );
}

/// The rows the notification center already holds for one account, and what they prove.
///
/// [items] is the union of every page fetched so far (any filter), live rows included, newest
/// first and deduped by id. A filter view is that union filtered in memory, so switching
/// all / unread / read or a course chip is instant and makes no request. Completeness is never
/// guessed from a short local list: a view is [isComplete] only when its own query is done, the
/// canonical (unfiltered) query is done, or a confirmed all-read leaves only notifications
/// created since (which arrive live, or in the entry refresh's first page). Short of that, the
/// first page of a view is still provably in hand when the local matching rows fill a server
/// page ([isFirstPageProven]: that many matching rows inside the canonical prefix means the
/// newest page of matches cannot reach past it); only when even that fails does the cache
/// fetch that filter's first page in the background, merging it into the union. Scrolling
/// pages the view's own query, skipping pages the union already covers.
class NotificationsCacheState {
  const NotificationsCacheState({this.items = const [], this.queries = const {}, this.pageSize, this.allReadProven = false});

  final List<AppNotification> items;
  final Map<NotificationFilterKey, NotificationQueryState> queries;

  /// Rows in a full server page, learned from the first page that came back with a cursor.
  /// Null until then (a first page without a cursor means the canonical query is done, which
  /// proves every view anyway).
  final int? pageSize;

  /// Everything was marked read (here or on another device) and nothing since has contradicted
  /// it, so the local unread rows are all the unread rows there are.
  final bool allReadProven;

  NotificationQueryState query(NotificationReadFilter read, String? courseId) =>
      queries[(read: read, courseId: courseId)] ?? const NotificationQueryState();

  NotificationQueryState get canonical => query(NotificationReadFilter.all, null);

  static bool matches(AppNotification item, NotificationReadFilter read, String? courseId) {
    if (courseId != null && item.courseId != courseId) return false;
    return switch (read) {
      NotificationReadFilter.all => true,
      NotificationReadFilter.unread => item.isUnread,
      NotificationReadFilter.read => !item.isUnread,
    };
  }

  List<AppNotification> visible(NotificationReadFilter read, String? courseId) => [
    for (final item in items)
      if (matches(item, read, courseId)) item,
  ];

  bool get anyUnread => items.any((n) => n.isUnread);

  /// The local rows matching this view are all of them: an empty view may say it is empty.
  bool isComplete(NotificationReadFilter read, String? courseId) {
    if (query(read, courseId).done || canonical.done) return true;
    return read == NotificationReadFilter.unread && allReadProven;
  }

  /// The newest server page of this view is already in hand, so showing it needs no request
  /// (more rows may still exist below; scrolling pages them in).
  bool isFirstPageProven(NotificationReadFilter read, String? courseId) {
    if (isComplete(read, courseId) || query(read, courseId).started) return true;
    final size = pageSize;
    return size != null && size > 0 && visible(read, courseId).length >= size;
  }

  bool isLoadingFor(NotificationReadFilter read, String? courseId) =>
      query(read, courseId).loading || (canonical.loading && !isFirstPageProven(read, courseId));

  Object? errorFor(NotificationReadFilter read, String? courseId) =>
      query(read, courseId).error ?? (canonical.started ? null : canonical.error);

  /// Nothing has landed yet and this view has no rows to show: the skeleton's turn.
  bool isInitialLoadingFor(NotificationReadFilter read, String? courseId) =>
      !canonical.started && canonical.error == null && visible(read, courseId).isEmpty;

  NotificationsCacheState copyWith({
    List<AppNotification>? items,
    Map<NotificationFilterKey, NotificationQueryState>? queries,
    int? pageSize,
    bool? allReadProven,
  }) => NotificationsCacheState(
    items: items ?? this.items,
    queries: queries ?? this.queries,
    pageSize: pageSize ?? this.pageSize,
    allReadProven: allReadProven ?? this.allReadProven,
  );
}

/// The notification center's in-memory cache for [userId], kept (not auto-disposed) so leaving
/// and returning shows the loaded rows at once. Keyed by user and cleared the moment a
/// different account (or none) is signed in, so one account's rows never show for another.
/// The page drives it with [NotificationsCache.enter] / `ensureFilter` / `loadMore`; live
/// frames reach it through [NotificationsCache.applyLive] whether the page is open or not.
final notificationsCacheProvider = NotifierProvider.family<NotificationsCache, NotificationsCacheState, String?>(NotificationsCache.new);

class NotificationsCache extends Notifier<NotificationsCacheState> {
  NotificationsCache(this.userId);

  final String? userId;

  /// Bumped when the cache is cleared, so a fetch that started for the previous account (or
  /// before the clear) cannot land its rows afterwards.
  int _generation = 0;

  /// When a page last landed; entering again inside [_refreshThrottle] reuses the cache as is.
  DateTime? _lastFetchAt;

  static const _refreshThrottle = Duration(seconds: 30);

  /// The filter the open page is showing, so a canonical fetch that lands after a switch can
  /// still prove (or background-fetch) the view the reader is actually looking at.
  NotificationFilterKey? _desired;

  /// Filter combinations with a fetch in flight; one at a time per combination.
  final Set<NotificationFilterKey> _busy = {};

  /// Ids the server has confirmed read (a fetched row, a live frame, a landed request): an
  /// optimistic rollback must not unread one of these.
  final Set<String> _serverReadIds = {};

  /// Live all-read frames seen, so a failed optimistic all-read does not undo one.
  int _liveAllReadGeneration = 0;

  @override
  NotificationsCacheState build() {
    ref.listen(authStateProvider, (_, next) {
      final uid = next is SignedIn ? next.userId : null;
      if (uid == userId) return;
      // After the auth change settles, not inside its notification: switching straight back
      // to this account in the same breath keeps the cache.
      scheduleMicrotask(() {
        final auth = ref.read(authStateProvider);
        if ((auth is SignedIn ? auth.userId : null) != userId) _clear();
      });
    });
    return const NotificationsCacheState();
  }

  void _clear() {
    _generation++;
    _lastFetchAt = null;
    _desired = null;
    _serverReadIds.clear();
    state = const NotificationsCacheState();
  }

  NotificationsRepository get _repo => ref.read(notificationsRepositoryProvider);

  void setDesiredFilter(NotificationReadFilter read, String? courseId) => _desired = (read: read, courseId: courseId);

  void clearDesiredFilter(NotificationReadFilter read, String? courseId) {
    if (_desired == (read: read, courseId: courseId)) _desired = null;
  }

  void _ensureDesired() {
    final desired = _desired;
    if (desired != null) unawaited(ensureFilter(desired.read, desired.courseId));
  }

  /// Entering the page: the first entry reads the canonical first page; a later entry shows
  /// the cache at once and re-reads that page in the background (throttled), merging what
  /// changed while away — new rows, read states — without dropping deeper loaded pages.
  Future<void> enter() async {
    if (userId == null) return;
    if (!state.canonical.started) {
      await _fetchGuarded(_canonicalKey, firstPage: true);
      return;
    }
    final last = _lastFetchAt;
    if (last != null && DateTime.now().difference(last) < _refreshThrottle) return;
    await _refreshCanonical();
  }

  /// The refresh command on the page: what [enter] does, without waiting out the throttle.
  Future<void> refresh(NotificationReadFilter read, String? courseId) async {
    if (userId == null) return;
    if (!state.canonical.started || state.query(read, courseId).error != null) return retry(read, courseId);
    await _refreshCanonical();
  }

  /// The live socket reconnected after a gap: what was missed is only in the first page.
  /// Spread over a few seconds like Home's reconnect re-read — a deploy drops every socket
  /// at once, and every cache asking for its first page in the same moment is a herd.
  Future<void> refreshAfterReconnect() async {
    if (userId == null || !state.canonical.started) return;
    final gen = _generation;
    await Future<void>.delayed(Duration(milliseconds: (userId.hashCode & 0x7fffffff) % 3000));
    if (gen != _generation || !state.canonical.started) return;
    await _refreshCanonical();
  }

  /// A filter was selected: show the local rows; fetch only when they cannot prove the first
  /// page (see [NotificationsCacheState.isFirstPageProven]).
  Future<void> ensureFilter(NotificationReadFilter read, String? courseId) async {
    if (userId == null || state.isFirstPageProven(read, courseId)) return;
    final key = (read: read, courseId: courseId);
    if (_busy.contains(key) || state.query(read, courseId).error != null) return;
    // A failed first canonical page waits for the retry row (or re-entering), never for the
    // desired-filter check after a fetch to ask again in a loop.
    if (!state.canonical.started && state.canonical.error != null) return;
    if (key == _canonicalKey || !state.canonical.started) {
      // The canonical page first: it may prove this view locally, and the desired-filter
      // check after it lands fetches the view itself only if it still cannot.
      await enter();
      return;
    }
    await _fetchGuarded(key, firstPage: true);
  }

  /// The reader reached the end of a view: page its own query until new rows appear or the
  /// server runs out. Pages the union already covers (a filtered first page the canonical
  /// prefix contained, re-walking after a refresh gap) are skipped without showing a stall.
  Future<void> loadMore(NotificationReadFilter read, String? courseId) async {
    if (userId == null || state.isComplete(read, courseId)) return;
    final key = (read: read, courseId: courseId);
    if (_busy.contains(key) || state.query(read, courseId).error != null) return;
    if (!state.isFirstPageProven(read, courseId)) {
      await ensureFilter(read, courseId);
      return;
    }
    _busy.add(key);
    try {
      while (!state.isComplete(read, courseId) && state.query(read, courseId).error == null) {
        final beforeMatching = state.visible(read, courseId).length;
        final beforeTotal = state.items.length;
        await _fetchQuery(key, firstPage: !state.query(read, courseId).started);
        final grew = key == _canonicalKey ? state.items.length > beforeTotal : state.visible(read, courseId).length > beforeMatching;
        if (grew || state.query(read, courseId).done) break;
      }
    } finally {
      _busy.remove(key);
    }
    _ensureDesired();
  }

  /// The retry row / error view: clear the failure and ask again for what the view needs.
  Future<void> retry(NotificationReadFilter read, String? courseId) async {
    final key = (read: read, courseId: courseId);
    if (state.query(read, courseId).error != null) {
      _setQuery(key, state.query(read, courseId).copyWith(clearError: true));
    }
    if (!state.canonical.started && state.canonical.error != null) {
      _setQuery(_canonicalKey, state.canonical.copyWith(clearError: true));
    }
    if (!state.isFirstPageProven(read, courseId)) {
      await ensureFilter(read, courseId);
    } else {
      await loadMore(read, courseId);
    }
  }

  /// One row tapped: read in the cache at once (every filter view and the dot follow), the
  /// request behind it, rolled back if it fails — unless the server confirmed the read
  /// meanwhile (a live frame), which a rollback must not undo.
  Future<void> markRead(AppNotification item) async {
    if (userId == null || !item.isUnread) return;
    final gen = _generation;
    _replaceItem(item.asRead(DateTime.now()));
    _settleDot();
    try {
      await _repo.markRead(item.id);
      if (gen == _generation) _serverReadIds.add(item.id);
    } on Object {
      if (gen != _generation || _serverReadIds.contains(item.id)) return;
      final current = _itemById(item.id);
      if (current != null) _replaceItem(current.asUnread());
      ref.read(hasUnreadNotificationsProvider(userId).notifier).markHasUnread();
    }
  }

  /// Everything read, optimistically: local rows and the dot settle at once and the unread
  /// view is proven empty; a failed request puts the unread rows back and rethrows for the
  /// page's toast.
  Future<void> markAllRead() async {
    if (userId == null) return;
    final gen = _generation;
    final liveGen = _liveAllReadGeneration;
    final wasProven = state.allReadProven;
    final unreadIds = {
      for (final n in state.items)
        if (n.isUnread) n.id,
    };
    final now = DateTime.now();
    state = state.copyWith(items: [for (final n in state.items) n.isUnread ? n.asRead(now) : n], allReadProven: true);
    ref.read(hasUnreadNotificationsProvider(userId).notifier).markAllRead();
    try {
      await _repo.markAllRead();
      if (gen == _generation) _serverReadIds.addAll(unreadIds);
    } on Object {
      if (gen == _generation) {
        state = state.copyWith(
          items: [for (final n in state.items) unreadIds.contains(n.id) && !_serverReadIds.contains(n.id) ? n.asUnread() : n],
          allReadProven: wasProven || _liveAllReadGeneration != liveGen,
        );
        if (state.anyUnread) {
          ref.read(hasUnreadNotificationsProvider(userId).notifier).markHasUnread();
        } else {
          _settleDot();
        }
      }
      rethrow;
    }
  }

  /// One live frame from the personal channel, applied to the cache whether the page is open
  /// or not, so returning to it needs no catch-up read for what the socket already said.
  void applyLive(NotificationLiveEvent event) {
    if (userId == null) return;
    switch (event) {
      case NotificationCreatedEvent(:final item):
        if (item.id.isEmpty) return;
        state = state.copyWith(items: _merged([item]));
        _settleDot();
      case NotificationReadEvent(:final id):
        _serverReadIds.add(id);
        final item = _itemById(id);
        if (item != null && item.isUnread) _replaceItem(item.asRead(DateTime.now()));
        _settleDot();
      case NotificationAllReadEvent():
        _liveAllReadGeneration++;
        final now = DateTime.now();
        _serverReadIds.addAll(state.items.map((n) => n.id));
        state = state.copyWith(items: [for (final n in state.items) n.isUnread ? n.asRead(now) : n], allReadProven: true);
        ref.read(hasUnreadNotificationsProvider(userId).notifier).markAllRead();
    }
  }

  AppNotification? _itemById(String id) {
    for (final n in state.items) {
      if (n.id == id) return n;
    }
    return null;
  }

  void _replaceItem(AppNotification next) {
    if (_itemById(next.id) == null) return;
    state = state.copyWith(items: [for (final n in state.items) n.id == next.id ? next : n]);
  }

  void _setQuery(NotificationFilterKey key, NotificationQueryState query) {
    state = state.copyWith(queries: {...state.queries, key: query});
  }

  /// The dot from the rows in hand, with no unread-count request: lit while any local row is
  /// unread, cleared only when the unread view is proven complete.
  void _settleDot() {
    if (userId == null) return;
    ref
        .read(hasUnreadNotificationsProvider(userId).notifier)
        .applyListState(anyUnread: state.anyUnread, complete: state.isComplete(NotificationReadFilter.unread, null));
  }

  /// The union with [incoming] merged in, newest first, deduped by id. The server copy wins
  /// except for read state, which only moves one way: a row read locally (optimistically, or
  /// by a live frame) is never unread by a page fetched before that landed.
  List<AppNotification> _merged(Iterable<AppNotification> incoming) {
    final byId = {for (final n in state.items) n.id: n};
    for (final n in incoming) {
      if (n.id.isEmpty) continue;
      final old = byId[n.id];
      byId[n.id] = old == null || n.readAt != null || old.readAt == null ? n : n.asRead(old.readAt!);
      if (n.readAt != null) _serverReadIds.add(n.id);
    }
    return byId.values.toList()..sort((a, b) {
      final byTime = b.createdAt.compareTo(a.createdAt);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });
  }

  int? _pageSizeFrom(NotificationPage page) => page.nextCursor != null && page.items.isNotEmpty ? page.items.length : null;

  Future<void> _fetchGuarded(NotificationFilterKey key, {required bool firstPage}) async {
    if (_busy.contains(key)) return;
    _busy.add(key);
    try {
      await _fetchQuery(key, firstPage: firstPage);
    } finally {
      _busy.remove(key);
    }
    _ensureDesired();
  }

  /// One page of [key]'s query, merged into the union. The caller holds the busy mark.
  Future<void> _fetchQuery(NotificationFilterKey key, {required bool firstPage}) async {
    final gen = _generation;
    final before = state.query(key.read, key.courseId);
    _setQuery(key, before.copyWith(loading: true, clearError: true));
    try {
      final page = await _repo.list(cursor: firstPage ? null : before.cursor, courseId: key.courseId, read: key.read);
      if (gen != _generation) return;
      _lastFetchAt = DateTime.now();
      final knownIds = {for (final n in state.items) n.id};
      // An unread row the cache had never seen, found below the head, contradicts a proven
      // all-read: the proof goes, and the unread view proves itself again before claiming.
      final contradictsAllRead = state.allReadProven && page.items.any((n) => n.isUnread && !knownIds.contains(n.id));
      state = state.copyWith(
        items: _merged(page.items),
        queries: {
          ...state.queries,
          key: NotificationQueryState(started: true, cursor: page.nextCursor),
        },
        pageSize: _pageSizeFrom(page) ?? state.pageSize,
        allReadProven: contradictsAllRead ? false : state.allReadProven,
      );
      _settleDot();
    } on Object catch (e) {
      if (gen != _generation) return;
      _setQuery(key, state.query(key.read, key.courseId).copyWith(loading: false, error: e));
    }
  }

  /// Re-read the canonical first page over a warm cache. The deeper cursor stays (it is a
  /// position in the same order, and the merged head does not move it) unless the page shows
  /// a gap — new rows whose page does not reach any row already held, with more below — in
  /// which case unseen rows may sit between the page and the cache: every query proof is
  /// dropped, the canonical cursor restarts from this page, and the open view re-proves
  /// itself (locally if it can, one background page if it cannot). A failed refresh over
  /// rows in hand is silent; the next entry tries again.
  Future<void> _refreshCanonical() async {
    if (_busy.contains(_canonicalKey)) return;
    _busy.add(_canonicalKey);
    final gen = _generation;
    _setQuery(_canonicalKey, state.canonical.copyWith(loading: true, clearError: true));
    try {
      final page = await _repo.list(read: NotificationReadFilter.all);
      if (gen != _generation) return;
      _lastFetchAt = DateTime.now();
      final knownIds = {for (final n in state.items) n.id};
      final gap =
          page.nextCursor != null &&
          page.items.isNotEmpty &&
          !knownIds.contains(page.items.last.id) &&
          page.items.any((n) => !knownIds.contains(n.id));
      final contradictsAllRead = state.allReadProven && page.items.any((n) => n.isUnread && !knownIds.contains(n.id));
      state = state.copyWith(
        items: _merged(page.items),
        queries: gap
            ? {_canonicalKey: NotificationQueryState(started: true, cursor: page.nextCursor)}
            : {...state.queries, _canonicalKey: state.canonical.copyWith(loading: false, clearError: true)},
        pageSize: _pageSizeFrom(page) ?? state.pageSize,
        allReadProven: gap || contradictsAllRead ? false : state.allReadProven,
      );
      _settleDot();
    } on Object catch (e) {
      if (gen != _generation) return;
      _setQuery(
        _canonicalKey,
        state.canonical.copyWith(loading: false, error: state.canonical.started ? null : e, clearError: state.canonical.started),
      );
    } finally {
      _busy.remove(_canonicalKey);
    }
    _ensureDesired();
  }
}

/// The master push switch of [userId] (`GET|PUT /notifications/preferences`), keyed by user
/// like the unread dot. The per-kind switches beside it keep their own account values; turning
/// this off stops push delivery without clearing them.
final pushEnabledProvider = AsyncNotifierProvider.autoDispose.family<PushEnabled, bool, String?>(PushEnabled.new, retry: noRetry);

class PushEnabled extends AsyncNotifier<bool> {
  PushEnabled(this.userId);

  final String? userId;

  @override
  Future<bool> build() async {
    if (userId == null) return true;
    return ref.watch(notificationsRepositoryProvider).pushEnabled();
  }

  /// Saves [enabled] at once, showing it while the request runs; undone (and rethrown) on failure.
  Future<void> setEnabled(bool enabled) async {
    final before = state.value ?? true;
    state = AsyncData(enabled);
    try {
      final saved = await ref.read(notificationsRepositoryProvider).setPushEnabled(enabled);
      if (ref.mounted) state = AsyncData(saved);
    } on Object {
      if (ref.mounted) state = AsyncData(before);
      rethrow;
    }
  }
}
