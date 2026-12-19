import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'live_controller.dart' show liveProvider;

/// What a screen does when the server says "something in this scope changed" (`course.changed`, docs/02-SDD.md 9.4.3): it reads
/// what it shows ONCE, after a random wait of 0..[liveChangedSpread], and a second hint that arrives while a read is waiting adds
/// nothing. So a class of 1,000 hearing one hint reaches the API over two seconds, and a burst of hints is one read per screen.
///
///     // in build(), or in a notifier's build():
///     listenCourseChanged(ref, courseId, 'groups', () => ref.invalidate(groupsProvider(courseId)));
const liveChangedSpread = Duration(seconds: 2);

final _random = math.Random();

/// The wait before such a read; tests set it to zero (flutter_test_config.dart), so the read happens at once.
@visibleForTesting
Duration Function() liveChangedDelay = () => Duration(milliseconds: _random.nextInt(liveChangedSpread.inMilliseconds + 1));

final _waiting = <String>{};

/// Runs [read] after [liveChangedDelay], unless one with the same [key] is already waiting. [read] checks itself that its screen
/// is still there.
void spreadChanged(String key, void Function() read) {
  if (!_waiting.add(key)) return;
  void run() {
    _waiting.remove(key);
    read();
  }

  final wait = liveChangedDelay();
  if (wait == Duration.zero) {
    run();
  } else {
    Timer(wait, run);
  }
}

void _onChanged(Object owner, String courseId, String scope, int? prev, int? next, void Function() reload, bool Function()? active) {
  if (next == null || next == prev) return;
  spreadChanged('$courseId/$scope/${identityHashCode(owner)}', () {
    if (active == null || active()) reload();
  });
}

/// Call from `build()` of a ConsumerWidget / ConsumerState: [reload] runs once (spread over 0..2 s) after each `course.changed` of
/// [scope] for this course. A scope or course the socket has not heard of costs nothing. [active] (optional) says whether the
/// screen still wants it (`() => mounted`).
void listenCourseChanged(WidgetRef ref, String courseId, String scope, void Function() reload, {bool Function()? active}) {
  ref.listen<int?>(liveProvider(courseId).select((s) => s.changedRevision[scope]), (prev, next) {
    _onChanged(ref, courseId, scope, prev, next, reload, active);
  });
}

/// The same inside a provider / notifier (`build()`): the listener goes when the provider does.
void listenCourseChangedRef(Ref ref, String courseId, String scope, void Function() reload) {
  ref.listen<int?>(liveProvider(courseId).select((s) => s.changedRevision[scope]), (prev, next) {
    _onChanged(ref, courseId, scope, prev, next, reload, () => ref.mounted);
  });
}
