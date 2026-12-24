import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveStatus;
import 'course_models.dart';
import 'courses_repository.dart';

export 'course_models.dart' show CourseBadges;

final courseBadgesProvider = NotifierProvider.autoDispose.family<CourseBadgesNotifier, CourseBadges?, String>(CourseBadgesNotifier.new);

/// The course details whose brought-along counts were used: they are fresh only as the page opens.
final _usedBadges = Expando<bool>();

class CourseBadgesNotifier extends Notifier<CourseBadges?> {
  CourseBadgesNotifier(this.courseId);
  final String courseId;
  DateTime? _lastFetched;
  bool _refreshing = false;

  @override
  CourseBadges? build() {
    _lastFetched = null;
    _refreshing = false;
    unawaited(_first());
    return null;
  }

  /// The course page opening reads the course with its counts (`open=true`): those are used, once, instead of a
  /// request of their own.
  Future<void> _first() async {
    final opened = await _openedBadges();
    if (opened == null) return refresh();
    if (ref.mounted) {
      _counted();
      state = opened;
    }
  }

  Future<CourseBadges?> _openedBadges() async {
    try {
      // Only a course already being read: this never starts a read of the course just for its counts.
      // ignore: deprecated_member_use
      if (!ref.exists(courseProvider(courseId))) return null;
      final detail = await ref.read(courseProvider(courseId).future);
      if (detail.badges == null || _usedBadges[detail] == true) return null;
      _usedBadges[detail] = true;
      return detail.badges;
    } on Object {
      return null;
    }
  }

  /// The course's channel generation the counts belong to (the first one while it is still opening).
  int _countedOn = 0;

  void _counted() {
    _lastFetched = DateTime.now();
    _countedOn = _generation;
  }

  int get _generation {
    // ignore: deprecated_member_use
    return ref.exists(liveProvider(courseId)) ? ref.read(liveProvider(courseId)).reconnectRevision : 0;
  }

  /// Read again when the cached counts are older than [maxAge] (used on tab switches).
  Future<void> refreshIfStale([Duration maxAge = const Duration(seconds: 60)]) async {
    final last = _lastFetched;
    if (last != null && DateTime.now().difference(last) < maxAge) return;
    await refresh();
  }

  /// Read again immediately (e.g. after the member acts / hands in work).
  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final api = ref.read(apiClientProvider);
      final res = await apiCall(() => api.dio.get<Map<String, dynamic>>('/courses/$courseId/badges'));
      if (ref.mounted) {
        _counted();
        state = CourseBadges.fromJson(res.data!);
      }
    } on Object {
      // No counts; every tab still works.
    } finally {
      _refreshing = false;
    }
  }

  /// A new topic or reply by someone else arrived over the socket (no read): one more unseen post.
  void discussionPosted() {
    final s = state;
    if (s != null) state = s.copyWith(discussions: s.discussions + 1);
  }

  /// A student's new assignment arrived over the socket (no read): one more to hand in.
  void assignmentPublished() {
    final s = state;
    final n = s?.assignments;
    if (s != null && n != null) state = s.copyWith(assignments: n + 1);
  }

  /// The channel's generation; null while none is open.
  int? get _openGeneration {
    // ignore: deprecated_member_use
    final open = ref.exists(liveProvider(courseId)) && ref.read(liveProvider(courseId)).status == LiveStatus.open;
    return open ? _generation : null;
  }

  /// Discussions was opened: its count goes away now and on the server. With no post since the last count (the channel, open
  /// without a gap, would have told) there is nothing to mark.
  Future<void> discussionsSeen() async {
    final s = state;
    if (s != null && s.discussions == 0 && _openGeneration == _countedOn) return;
    if (s != null) state = s.copyWith(discussions: 0);
    try {
      final api = ref.read(apiClientProvider);
      await apiCall(() => api.dio.put<void>('/courses/$courseId/discussions/seen'));
      _countedOn = _generation;
    } on Object {
      // Shown again next time; harmless.
    }
  }
}
