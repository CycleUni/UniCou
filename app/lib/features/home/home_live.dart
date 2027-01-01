import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/activity/activity_monitor.dart';
import '../../core/auth/auth_state.dart';
import '../../core/config/env.dart';
import '../../core/network/api_base.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/platform/capabilities.dart';
import '../../core/platform/device_id.dart';
import '../../core/realtime/course_changed.dart' show spreadChanged;
import '../../core/realtime/home_relay.dart';
import '../../core/realtime/live_controller.dart' show liveBackgroundGrace, liveConnectorProvider, liveLinger;
import '../../core/realtime/live_socket.dart';
import '../../core/storage/page_cache.dart' show mayRefreshOnReturn;
import '../../core/time/clock.dart';
import '../courses/courses_repository.dart' show coursesFreshnessProvider;
import '../friends/friends_repository.dart' show friendsProvider;
import '../notifications/notification_models.dart';
import '../notifications/notifications_repository.dart';
import 'home_hints.dart';
import 'home_repository.dart';

/// Coalesces a burst of nudges (several courses closing at the bell) into one `GET /me/home`.
const homeNudgeDebounce = Duration(milliseconds: 600);

/// A nudge reaches every member's App at the same moment (a teacher opens attendance for a class of 1000): each App
/// waits a random extra 0..[homeNudgeSpread] so their `GET /me/home` reach the API spread over a few seconds.
const homeNudgeSpread = Duration(seconds: 3);

/// Home's live channel (one socket per user, `GET /me/live/ws`): the server nudges `home.changed` when any of
/// the user's courses opens or closes attendance or an activity. A nudge that carries its row is applied in place;
/// a bare one makes Home re-read `GET /me/home`. A reconnect also re-reads once, for what was missed meanwhile.
/// The same socket carries the notification center's frames (`notification.created` / `notification.read`):
/// they light or clear the unread dot and reach the open notification page, never a toast — in class or in an
/// exam a push only lights the dot. The signed-in shell keeps this provider alive, so the socket (and the dot)
/// stays up on course pages above the shell too, not only while Home is showing.
/// In a course the nudges come over the course's own socket while no other copy of the App has Home open ([HomeRelay]).
/// The first connect uses the ticket `GET /me/home` handed out, so opening Home costs no ticket request. Same dialing rules as the course channel:
/// retries only while someone is using the app, native apps drop it after a while in the background.
final homeLiveProvider = Provider.autoDispose<HomeLive>((ref) {
  // A different user (sign-out, sign-in) gets a new socket.
  final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  // A page outside the shell opened by its address (the account, a notification) takes the shell away for a moment: the socket
  // stays for [liveLinger], so coming back asks for no ticket and dials nothing.
  if (userId != null) {
    final keep = ref.keepAlive();
    Timer? linger;
    ref.onCancel(() => linger = Timer(liveLinger, keep.close));
    ref.onResume(() => linger?.cancel());
    ref.onDispose(() => linger?.cancel());
  }
  final live = HomeLive(ref);
  ref.onDispose(live.dispose);
  return live;
});

class HomeLive {
  HomeLive(this._ref) {
    final activity = _activity = _ref.read(activityMonitorProvider);
    _socket = LiveSocket(
      uri: homeSocketUri(Env.apiBase, Uri.base),
      connector: _ref.read(liveConnectorProvider),
      fetchProtocols: _fetchProtocols,
      canRetry: () => activity.active.value,
      helloExtra: () => {'device_id': _ref.read(liveClientIdProvider)},
    );
    _sub = _socket.events.listen(_onEvent);
    _relayed = _relay.changes.listen(_onEvent);
    _socket.status.addListener(_onStatus);
    activity.active.addListener(_onActivity);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    scheduleMicrotask(_socket.start);
  }

  final Ref _ref;
  late final LiveSocket _socket;
  late final ActivityMonitor _activity;
  late final StreamSubscription<LiveEnvelope> _sub;
  late final HomeRelay _relay = _ref.read(homeRelayProvider);
  late final StreamSubscription<LiveEnvelope> _relayed;
  AppLifecycleListener? _lifecycle;
  Timer? _debounce;
  Timer? _background;
  bool _connectedOnce = false;

  LiveSocket get socket => _socket;

  /// The Home summary's ticket already used (each opens one socket).
  List<String>? _usedTicket;

  Future<List<String>> _fetchProtocols() async {
    final fromHome = await _homeTicket();
    if (fromHome != null) return fromHome;
    return apiCall(() async {
      final res = await _ref.read(apiClientProvider).dio.post<Map<String, dynamic>>('/me/live/ticket', data: const <String, Object?>{});
      return (res.data!['protocols'] as List<dynamic>).cast<String>();
    });
  }

  /// The ticket of the Home summary, while unused and fresh. The very first connect waits for Home's own fetch
  /// (started at the same moment) rather than asking for a ticket of its own.
  Future<List<String>?> _homeTicket() async {
    try {
      final home = _ref.read(homeProvider);
      final summary = home.value ?? (_connectedOnce ? null : await _ref.read(homeProvider.future).timeout(const Duration(seconds: 10)));
      final ticket = summary?.liveTicket;
      if (ticket == null || identical(ticket.protocols, _usedTicket)) return null;
      if (!ticket.freshAt(_ref.read(clockProvider)().millisecondsSinceEpoch)) return null;
      _usedTicket = ticket.protocols;
      return ticket.protocols;
    } on Object {
      return null;
    }
  }

  String? get _userId {
    final auth = _ref.read(authStateProvider);
    return auth is SignedIn ? auth.userId : null;
  }

  /// Without a socket this copy does not hear of another one that opens Home.
  void _onStatus() {
    if (_socket.status.value != LiveStatus.open) _relay.setAlone(false);
  }

  void _onEvent(LiveEnvelope e) {
    switch (e.type) {
      case 'home.alone':
        _relay.setAlone(e.data['alone'] == true);
      case 'snapshot':
        _relay.setAlone(e.data['alone'] == true);
        // The first connect follows Home's own fetch; a reconnect may have missed nudges. A deploy drops every
        // Home socket at once, so the re-read after a reconnect is spread like a nudge's. That re-read also
        // settles the unread dot (its `has_unread`): a notification that arrived while the socket was down
        // never lit it, and no unread-count request is made for it. The notification cache re-reads its
        // first page the same way, for frames missed while the socket was down.
        if (_connectedOnce) {
          _refresh(spread: true);
          unawaited(_ref.read(notificationsCacheProvider(_userId).notifier).refreshAfterReconnect());
          // ignore: deprecated_member_use
          if (_ref.exists(coursesFreshnessProvider)) _ref.read(coursesFreshnessProvider).markSignal();
        } else if (_homeMissing) {
          // Started without a connection, and here it is: nothing else would read Home until the person asks.
          _refresh(spread: true, unlessRead: true);
        }
        _connectedOnce = true;
      case 'home.changed':
        if (!_ref.read(homeProvider.notifier).apply(e.data)) _refresh(spread: true);
      case 'friends.changed':
        // A friend request came, was accepted or withdrawn (docs/02-SDD.md 9.4.6): the list is read once, and (a list nobody watches is only dropped, not read).
        spreadChanged('friends', () {
          if (_ref.mounted) _ref.invalidate(friendsProvider);
        });
      case 'home.hint':
        // Something new in a course I am not in: a badge and, where Home shows it, the row, with no request. What cannot be applied
        // waits for the next Home load (the reconcile); a hint never makes Home re-read.
        for (final h in HomeHint.parseAll(e.data)) {
          _ref.read(courseNewProvider.notifier).hint(h);
          _ref.read(homeProvider.notifier).applyHint(h);
        }
      case 'notification.created':
        // `data: {item: {id, kind, course_id, course_name, course_color, ref_id, title, body,
        // created_at, read_at, link}}` — the same row `GET /notifications` returns. Light the dot
        // at once (no request, no toast) and merge the row into the notification cache, open
        // page or not, so the center shows it without a re-read.
        final raw = e.data['item'];
        if (raw is! Map) return;
        final item = AppNotification.fromJson(Map<String, dynamic>.from(raw));
        if (item.id.isEmpty) return;
        if (item.isUnread) _ref.read(hasUnreadNotificationsProvider(_userId).notifier).markHasUnread();
        final event = NotificationCreatedEvent(item);
        _ref.read(notificationsCacheProvider(_userId).notifier).applyLive(event);
        _ref.read(notificationLiveEventsProvider.notifier).emit(event);
      case 'notification.read':
        // `data: {id, all}` — marked read here or on another device. All read clears the dot
        // outright. One read cannot say whether others are still unread, and asking would cost
        // the request this dot no longer makes: the cache settles it from its loaded rows when
        // they prove the unread view complete, and otherwise the next Home load's `has_unread`
        // does. The cache applies the same change to its rows either way; this device's own
        // optimistic update makes that a no-op for its own taps.
        if (e.data['all'] == true) {
          _ref.read(hasUnreadNotificationsProvider(_userId).notifier).markAllRead();
          const event = NotificationAllReadEvent();
          _ref.read(notificationsCacheProvider(_userId).notifier).applyLive(event);
          _ref.read(notificationLiveEventsProvider.notifier).emit(event);
        } else {
          final id = e.data['id']?.toString();
          if (id == null || id.isEmpty) return;
          final event = NotificationReadEvent(id);
          _ref.read(notificationsCacheProvider(_userId).notifier).applyLive(event);
          _ref.read(notificationLiveEventsProvider.notifier).emit(event);
        }
    }
  }

  final _random = Random();

  /// Home could not be read, and nothing is reading it now.
  bool get _homeMissing {
    final home = _ref.read(homeProvider);
    return !home.isLoading && (home.hasError || !home.hasValue);
  }

  /// [wait]: on top of the debounce. [unlessRead]: only if Home is still missing by then.
  void _refresh({bool spread = false, Duration wait = Duration.zero, bool unlessRead = false}) {
    _debounce?.cancel();
    final extra = spread ? Duration(milliseconds: _random.nextInt(homeNudgeSpread.inMilliseconds + 1)) : wait;
    _debounce = Timer(homeNudgeDebounce + extra, () {
      if (!unlessRead || _homeMissing) _ref.invalidate(homeProvider);
    });
  }

  /// Back in the App: Home is read again once it is old. Through [_refresh], whose debounce makes one request of this and of
  /// the re-read a reconnecting socket asks for. A socket that is not open yet gets the time to ask, spread included; without a
  /// connection the read happens all the same.
  void _refreshOnReturn() {
    if (!mayRefreshOnReturn(_ref.read(authStateProvider))) return;
    if (_ref.read(homeFreshnessProvider).takeReturn(_ref.read(clockProvider)())) {
      _refresh(wait: _socket.status.value == LiveStatus.open ? Duration.zero : homeNudgeSpread);
    }
  }

  void _onActivity() {
    if (_activity.active.value) _socket.resume();
  }

  void _onLifecycle(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.resumed:
        _background?.cancel();
        _background = null;
        _refreshOnReturn();
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        if (PlatformCapabilities.current().keepsSocketInBackground) return;
        _background ??= Timer(liveBackgroundGrace, () {
          _background = null;
          _socket.suspend();
        });
      default:
    }
  }

  void dispose() {
    _debounce?.cancel();
    _background?.cancel();
    _lifecycle?.dispose();
    _activity.active.removeListener(_onActivity);
    unawaited(_sub.cancel());
    unawaited(_relayed.cancel());
    _socket.status.removeListener(_onStatus);
    _relay.setAlone(false);
    unawaited(_socket.dispose());
  }
}
