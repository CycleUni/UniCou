import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'course_changed.dart' show spreadChanged;
import 'live_controller.dart' show liveProvider;

/// The least time between two reads of a screen that hints keep current (the staff grades table, exam statistics, the grading
/// list, the student's grade card): however many hints arrive, it reads at most once per gap, and a hint inside the gap becomes
/// ONE trailing read when the gap ends. It comes on top of the 0..2 s spread of [spreadChanged] (server copy:
/// POLICY.LIVE_CHANGED_READ_GAP_MS). A long grading session is thus ~6 reads a minute per open screen, not one per graded answer.
const changedReadGap = Duration(seconds: 10);

/// Reads on hints, at most once per [gap]. Own one per screen (a `State` field), call [hint] from every signal that says "what I
/// show may have changed" and [dispose] with the screen.
///
/// The first hint after a quiet time reads (after the usual spread); while the gap runs further hints only remember that one is
/// owed. Timers, not wall-clock time, so tests drive it with `pump` / `fakeAsync`.
class ChangedReader {
  ChangedReader(this.read, {this.gap = changedReadGap, this.active});

  /// The read; called at most once per gap, only while [active] says the screen is still there. Settable for a provider, which
  /// rebuilds (and so re-points it) while its reader lives on.
  void Function() read;
  final Duration gap;
  final bool Function()? active;
  late final String _key = 'reader/${identityHashCode(this)}';

  Timer? _cooldown;
  bool _owed = false;
  bool _disposed = false;

  /// Reads performed so far (tests).
  @visibleForTesting
  int reads = 0;

  void hint() {
    if (_disposed) return;
    if (_cooldown != null) {
      _owed = true;
      return;
    }
    _cooldown = Timer(gap, _gapEnded);
    spreadChanged(_key, () {
      if (_disposed || !(active?.call() ?? true)) return;
      reads++;
      read();
    });
  }

  void _gapEnded() {
    _cooldown = null;
    if (_owed && !_disposed) {
      _owed = false;
      hint();
    }
  }

  void dispose() {
    _disposed = true;
    _cooldown?.cancel();
    _cooldown = null;
  }
}

/// Feeds [reader] from the `course.changed` hints of [scope] for this course (call from `build()`). With [onlyId], a hint that
/// names another row is ignored (hints of one scope merge in the Durable Object and drop the id when they differ, so an empty id
/// counts as "anything").
void listenChangedScope(WidgetRef ref, String courseId, String scope, ChangedReader reader, {String? onlyId}) {
  ref.listen<int?>(liveProvider(courseId).select((s) => s.changedRevision[scope]), (prev, next) {
    if (next == null || next == prev) return;
    if (onlyId != null) {
      final named = ref.read(liveProvider(courseId)).changedId[scope] ?? '';
      if (named.isNotEmpty && named != onlyId) return;
    }
    reader.hint();
  });
}

/// Feeds [reader] after the socket came back from a gap (nothing is replayed).
void listenReconnect(WidgetRef ref, String courseId, ChangedReader reader) {
  ref.listen<int>(liveProvider(courseId).select((s) => s.reconnectRevision), (prev, next) {
    if (prev != null && next != prev) reader.hint();
  });
}

/// The same for a provider's `build()`: the reader stops with the provider.
void listenChangedScopeRef(Ref ref, String courseId, String scope, ChangedReader reader) {
  ref.listen<int?>(liveProvider(courseId).select((s) => s.changedRevision[scope]), (prev, next) {
    if (next != null && next != prev) reader.hint();
  });
  ref.onDispose(reader.dispose);
}
