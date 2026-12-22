import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import 'course_models.dart';
import 'courses_repository.dart';

export 'course_models.dart' show CourseBadges;

final courseBadgesProvider = NotifierProvider.autoDispose.family<CourseBadgesNotifier, CourseBadges?, String>(CourseBadgesNotifier.new);

/// The course details whose brought-along counts were used: they are fresh only as the page opens.
final _usedBadges = Expando<bool>();

class CourseBadgesNotifier extends Notifier<CourseBadges?> {
  CourseBadgesNotifier(this.courseId);
  final String courseId;

  @override
  CourseBadges? build() {
    unawaited(_first());
    return null;
  }

  /// The course page opening reads the course with its counts (`open=true`): those are used, once, instead of a
  /// request of their own.
  Future<void> _first() async {
    final opened = await _openedBadges();
    if (opened == null) return refresh();
    if (ref.mounted) state = opened;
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

  /// Read again: on a tab switch and after the member acts (hands in work).
  Future<void> refresh() async {
    try {
      final api = ref.read(apiClientProvider);
      final res = await apiCall(() => api.dio.get<Map<String, dynamic>>('/courses/$courseId/badges'));
      if (ref.mounted) state = CourseBadges.fromJson(res.data!);
    } on Object {
      // No counts; every tab still works.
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

  /// Discussions was opened: its count goes away now and on the server.
  Future<void> discussionsSeen() async {
    final s = state;
    if (s != null) state = s.copyWith(discussions: 0);
    try {
      final api = ref.read(apiClientProvider);
      await apiCall(() => api.dio.put<void>('/courses/$courseId/discussions/seen'));
    } on Object {
      // Shown again next time; harmless.
    }
  }
}
