import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/activity/activity_monitor.dart';
import '../../core/auth/auth_state.dart';
import '../../core/config/env.dart';
import '../../core/network/api_base.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/course_changed.dart' show spreadChanged;
import '../../core/realtime/live_controller.dart' show liveBackgroundGrace, liveConnectorProvider;
import '../../core/realtime/live_socket.dart';
import '../../core/time/clock.dart';
import '../friends/friends_repository.dart' show friendsProvider;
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
/// The first connect uses the ticket `GET /me/home` handed out, so opening Home costs no ticket request. Same dialing rules as the course channel:
/// retries only while someone is using the app, native apps drop it after a while in the background.
final homeLiveProvider = Provider.autoDispose<HomeLive>((ref) {
  // A different user (sign-out, sign-in) gets a new socket.
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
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
    );
    _sub = _socket.events.listen(_onEvent);
    activity.active.addListener(_onActivity);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    scheduleMicrotask(_socket.start);
  }

  final Ref _ref;
  late final LiveSocket _socket;
  late final ActivityMonitor _activity;
  late final StreamSubscription<LiveEnvelope> _sub;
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

  void _onEvent(LiveEnvelope e) {
    switch (e.type) {
      case 'snapshot':
        // The first connect follows Home's own fetch; a reconnect may have missed nudges. A deploy drops every
        // Home socket at once, so the re-read after a reconnect is spread like a nudge's.
        if (_connectedOnce) _refresh(spread: true);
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
    }
  }

  final _random = Random();

  void _refresh({bool spread = false}) {
    _debounce?.cancel();
    final extra = spread ? Duration(milliseconds: _random.nextInt(homeNudgeSpread.inMilliseconds + 1)) : Duration.zero;
    _debounce = Timer(homeNudgeDebounce + extra, () => _ref.invalidate(homeProvider));
  }

  void _onActivity() {
    if (_activity.active.value) _socket.resume();
  }

  void _onLifecycle(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.resumed:
        _background?.cancel();
        _background = null;
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        if (kIsWeb) return;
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
    unawaited(_socket.dispose());
  }
}
