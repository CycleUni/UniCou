import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../activity/activity_monitor.dart';
import '../errors/app_error.dart';

/// Automatic retries (SDD §22.78). One policy for every provider ([appRetry], set on the ProviderScope), one for
/// polls ([PollLoop]): few attempts, growing waits with jitter, nothing while nobody is looking, then a button.

/// Waits before the automatic attempts of a failed read; after the last one the error and its retry button stay.
/// Two only: an attempt that times out takes 10 to 20 s by itself, and the page shows its skeleton meanwhile.
const autoRetryDelays = [Duration(seconds: 2), Duration(seconds: 6)];

/// A server that asks for a longer wait than this (`Retry-After`) gets no automatic attempt.
const autoRetryMaxWait = Duration(seconds: 15);

final _random = math.Random();

/// 0..1, drawn per wait; tests set it to zero (flutter_test_config.dart).
@visibleForTesting
double Function() retryJitter = _random.nextDouble;

/// [d] plus up to half of it, so clients that failed together do not come back together.
Duration withJitter(Duration d) => d + d * (retryJitter() * 0.5);

/// Whether anyone would see the result: the app is shown, online and in use. True while nothing watches that. Tests
/// replace it.
bool Function() autoRetryAllowed = _someoneIsThere;
bool _someoneIsThere() => ActivityMonitor.current?.active.value ?? true;

/// Failures that may pass by themselves: no answer, a gateway error, or "too many requests". Never any other 4xx,
/// nor a plain 500 (a fault in the request's own handling: it fails the same way again).
bool isTransient(Object error) =>
    error is AppError &&
    (error.code == 'client.errNetwork' || const {502, 503, 504, 429}.contains(error.status)) &&
    error.extra['reason'] != 'uniauth_refused';

/// The app-wide `ProviderScope(retry:)`: Riverpod's own default repeats every failure ten times, from 0.2 s apart.
/// While an attempt is owed the provider is loading (with the error inside); after the last it is an AsyncError.
Duration? appRetry(int retryCount, Object error) {
  if (retryCount >= autoRetryDelays.length || !isTransient(error) || !autoRetryAllowed()) return null;
  final asked = (error as AppError).retryAfter;
  // Throttled without saying for how long: leave it to the person.
  if (error.isThrottled && asked == null) return null;
  if (asked != null && asked > autoRetryMaxWait) return null;
  final wait = autoRetryDelays[retryCount];
  return withJitter(asked != null && asked > wait ? asked : wait);
}

/// For settings, form choices and everything whose page shows the error with a retry button at once: no automatic
/// attempt at all.
Duration? noRetry(int retryCount, Object error) => null;

/// Waits after the 1st, 2nd, … failed poll in a row (never shorter than the poll's own wait).
const pollFailureDelays = [Duration(seconds: 5), Duration(seconds: 10), Duration(seconds: 20), Duration(seconds: 40)];

/// A repeated read that ends: it waits [delays] (the last one repeats), longer after failures, asks nothing while
/// nobody is looking, and stops after [maxFailures] failures in a row or [maxPolls] polls. [onStopped] then lets the
/// page show a button for [retry].
class PollLoop {
  PollLoop({required this.delays, required this.poll, required this.onStopped, this.maxFailures = 5, this.maxPolls});

  final List<Duration> delays;

  /// One read; throws when it failed.
  final Future<void> Function() poll;
  final VoidCallback onStopped;
  final int maxFailures;

  /// Null: as long as the page wants it (it calls [stop]).
  final int? maxPolls;

  Timer? _timer;
  int _run = 0;
  int _polls = 0;
  int _failures = 0;
  bool _running = false;
  bool _stopped = false;

  /// Gave up; only [retry] (or a new [start]) goes on.
  bool get stopped => _stopped;

  /// Starts with a wait; does nothing while running or after it gave up.
  void start() {
    if (_running || _stopped) return;
    _begin();
    _arm();
  }

  /// The button: a fresh budget, and a read at once.
  void retry() {
    _begin();
    unawaited(_once(_run));
  }

  /// The page needs no more polls (or is gone).
  void stop() {
    _run++;
    _timer?.cancel();
    _running = false;
    _stopped = false;
  }

  void _begin() {
    _run++;
    _timer?.cancel();
    _polls = _failures = 0;
    _running = true;
    _stopped = false;
  }

  void _arm() {
    var wait = delays[math.min(_polls, delays.length - 1)];
    if (_failures > 0) {
      final failed = pollFailureDelays[math.min(_failures, pollFailureDelays.length) - 1];
      if (failed > wait) wait = failed;
    }
    final run = _run;
    _timer = Timer(withJitter(wait), () {
      if (run != _run) return;
      // Nobody looking (hidden, offline, idle): look again after the same wait, without a request.
      autoRetryAllowed() ? unawaited(_once(run)) : _arm();
    });
  }

  Future<void> _once(int run) async {
    _polls++;
    try {
      await poll();
      if (run != _run) return;
      _failures = 0;
    } on Object {
      if (run != _run) return;
      _failures++;
    }
    if (_failures >= maxFailures || (maxPolls != null && _polls >= maxPolls!)) {
      _running = false;
      _stopped = true;
      onStopped();
      return;
    }
    _arm();
  }
}
