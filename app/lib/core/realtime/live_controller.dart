import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../config/env.dart';
import '../network/api_base.dart';
import '../network/api_client.dart';
import '../network/providers.dart';
import '../platform/device_id.dart';
import 'live_connection.dart';
import 'live_socket.dart';
import 'live_state.dart';

/// How sockets are opened; tests swap in a fake.
final liveConnectorProvider = Provider<LiveConnector>((ref) => connectWebSocket);

/// Connectivity changes (connectivity_plus); tests override with an empty stream.
final connectivityChangesProvider = Provider<Stream<List<ConnectivityResult>>>((ref) {
  try {
    return Connectivity().onConnectivityChanged;
  } on Object {
    return const Stream.empty();
  }
});

/// Polling fallback interval while the socket is degraded (SDD §10.8).
const livePollInterval = Duration(seconds: 5);

/// Native apps drop the socket after this long in the background (SDD §16.7).
const liveBackgroundGrace = Duration(seconds: 30);

String _clientName() => kIsWeb ? 'web' : (defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android');

/// The latest course whose live channel ended because it was archived (`course.archived` + close 4010),
/// with a serial so the same course archived twice still notifies. The course shell reloads the course.
class CourseArchivedLive extends Notifier<({String courseId, int serial})?> {
  @override
  ({String courseId, int serial})? build() => null;

  void signal(String courseId) => state = (courseId: courseId, serial: (state?.serial ?? 0) + 1);
}

final courseArchivedLiveProvider = NotifierProvider<CourseArchivedLive, ({String courseId, int serial})?>(CourseArchivedLive.new);

/// Live state of one course, kept while a course page watches it.
final liveProvider = NotifierProvider.autoDispose.family<LiveController, LiveState, String>(LiveController.new);

class LiveController extends Notifier<LiveState> {
  LiveController(this.courseId);

  final String courseId;

  late LiveSocket _socket;
  Timer? _poll;
  Timer? _background;
  bool _hidden = false;
  AppLifecycleListener? _lifecycle;

  ApiClient get _api => ref.read(apiClientProvider);

  @override
  LiveState build() {
    final socket = _socket = LiveSocket(
      uri: liveSocketUri(Env.apiBase, Uri.base, courseId),
      connector: ref.watch(liveConnectorProvider),
      fetchProtocols: _fetchProtocols,
      helloExtra: () => {'client': _clientName(), 'app_version': '1.0.0', 'device_id': ref.read(deviceIdProvider)},
    );
    final sub = socket.events.listen(_apply);
    socket.status.addListener(_syncStatus);
    socket.degraded.addListener(_onDegraded);
    final net = ref.watch(connectivityChangesProvider).listen((r) {
      if (!r.contains(ConnectivityResult.none)) socket.reconnectNow();
    });
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    ref.onDispose(() {
      unawaited(sub.cancel());
      unawaited(net.cancel());
      _poll?.cancel();
      _background?.cancel();
      _lifecycle?.dispose();
      socket.status.removeListener(_syncStatus);
      socket.degraded.removeListener(_onDegraded);
      unawaited(socket.dispose());
    });
    // Start after build returns so listeners see the initial state first.
    scheduleMicrotask(socket.start);
    return const LiveState(status: LiveStatus.connecting);
  }

  Future<List<String>> _fetchProtocols() => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$courseId/live/ticket', data: const <String, Object?>{});
    return (res.data!['protocols'] as List<dynamic>).cast<String>();
  });

  /// The student's own check-in succeeded: no event carries it back, so fold it in here (the course
  /// "attendance" dot and the Live prompt go away at once).
  void recordMyCheckIn(String attendanceId, MyCheckIn mine) {
    final cur = state.attendance[attendanceId];
    if (cur == null) return;
    state = state.copyWith(
      attendance: {
        ...state.attendance,
        attendanceId: cur.copyWith(mine: mine),
      },
    );
  }

  void _apply(LiveEnvelope e) => state = reduceLive(state, e).copyWith(offsetMs: _socket.clockOffsetMs);

  void _syncStatus() {
    final stop = _socket.stopReason;
    final archivedNow = stop == LiveStop.courseArchived && state.stop != LiveStop.courseArchived;
    state = state.copyWith(status: _socket.status.value, stop: stop);
    if (archivedNow) {
      // Archiving closed every open sheet and activity on the server; no closing events follow.
      state = state.copyWith(attendance: const {}, activities: const {});
      ref.read(courseArchivedLiveProvider.notifier).signal(courseId);
    }
  }

  void _onDegraded() {
    state = state.copyWith(degraded: _socket.degraded.value);
    _syncPoll();
  }

  /// Polls only while degraded and shown: a background tab (or app) has nobody to show a snapshot to,
  /// and catches up with one poll when it comes back.
  void _syncPoll() {
    _poll?.cancel();
    _poll = null;
    if (_socket.degraded.value && !_hidden) {
      unawaited(pollOnce());
      _poll = Timer.periodic(livePollInterval, (_) => pollOnce());
    }
  }

  /// `GET /courses/{cid}/live` folded in as a snapshot (the WS fallback, and a manual refresh).
  Future<void> pollOnce() async {
    try {
      final res = await _api.dio.get<Map<String, dynamic>>('/courses/$courseId/live');
      final data = res.data ?? const {};
      final serverNow = data['server_now'];
      if (serverNow is int) _socket.observeServerTime(serverNow);
      _apply(LiveEnvelope(type: 'snapshot', seq: 0, ts: 0, data: data));
    } on DioException {
      // Keep the last known state; the banner already says the connection is down.
    }
  }

  /// Staff console / projector view (decides whether `attendance.code` is pushed).
  void setView(String mode) => _socket.setView(mode);

  void _onLifecycle(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.resumed:
        _background?.cancel();
        _background = null;
        if (_hidden) {
          _hidden = false;
          _syncPoll();
        }
        _socket.reconnectNow();
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        if (!_hidden) {
          _hidden = true;
          _syncPoll();
        }
        if (kIsWeb) return; // a background tab keeps its socket
        _background ??= Timer(liveBackgroundGrace, () {
          _background = null;
          _socket.suspend();
        });
      default:
    }
  }
}
