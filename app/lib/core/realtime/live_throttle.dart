import 'dart:async';

import 'package:flutter/foundation.dart';

/// A screen that follows a busy list (a roster during enrolment, 200 joins in a minute) reads it at most once per [minGap],
/// however many hints arrive: the first poke runs at once (leading), the pokes that follow while the gap is open become ONE read
/// at its end (trailing). On top of the random 0..2 s wait of `listenCourseChanged` (course_changed.dart) this is what keeps a
/// burst from being a stream of reads on the same client.
///
/// Server twin: LIVE_ROSTER_MIN_GAP_MS in api/src/lib/policy.ts.
const rosterLiveMinGap = Duration(seconds: 2);

/// Tests shorten it.
@visibleForTesting
Duration Function() liveMinGap = () => rosterLiveMinGap;

class LiveThrottle {
  LiveThrottle(this._run);

  final FutureOr<void> Function() _run;
  Timer? _cooling;
  bool _pending = false;
  bool _disposed = false;

  void poke() {
    if (_disposed) return;
    if (_cooling != null) {
      _pending = true; // one trailing read covers every poke of the gap
      return;
    }
    _fire();
  }

  void _fire() {
    _cooling = Timer(liveMinGap(), () {
      _cooling = null;
      if (_pending && !_disposed) {
        _pending = false;
        _fire();
      }
    });
    unawaited(Future.sync(_run));
  }

  void dispose() {
    _disposed = true;
    _cooling?.cancel();
    _cooling = null;
  }
}
