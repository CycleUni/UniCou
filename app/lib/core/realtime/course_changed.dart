import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/providers.dart';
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

/// What the last full read of something already covers, so a hint that says nothing new costs no request: the server sends the hint
/// of a write before it answers the write, so the hint of the reader's own change has usually been heard when the screen reads again
/// after saving. A hint heard before a read STARTED is in its answer; one heard later is not and still reads.
class HintLedger {
  HintLedger(this._container, this.courseId);

  /// One a screen keeps for a list it reads itself.
  factory HintLedger.of(BuildContext context, String courseId) => HintLedger(ProviderScope.containerOf(context, listen: false), courseId);

  final ProviderContainer _container;
  final String courseId;
  Map<String, int> _read = const {};

  /// The channel [_read] was counted on: another one counts from zero, so nothing noted on this one speaks of it.
  Object? _channel;

  /// `ApiClient.writes` as the last read started.
  int writesAtRead = -1;

  /// Runs [read], a read of everything the screen shows (the first page of a list). One that fails covers nothing.
  Future<T> during<T>(Future<T> Function() read) async {
    final before = (_read, _channel, writesAtRead);
    final live = liveProvider(courseId);
    // Only a channel that is open: a read never starts one.
    // ignore: deprecated_member_use
    final heard = _container.exists(live);
    _channel = heard ? _container.read(live.notifier) : null;
    _read = heard ? _container.read(live).changedRevision : const {};
    writesAtRead = _container.read(apiClientProvider).writes;
    try {
      return await read();
    } on Object {
      _read = before.$1;
      _channel = before.$2;
      writesAtRead = before.$3;
      rethrow;
    }
  }

  bool covers(String scope, int revision) =>
      _channel != null && identical(_channel, _container.read(liveProvider(courseId).notifier)) && (_read[scope] ?? 0) >= revision;

  /// Whether no hint of [scopes] came since the last read started.
  bool upToDate(Iterable<String> scopes) {
    final now = _container.read(liveProvider(courseId)).changedRevision;
    return scopes.every((s) => now[s] == null || covers(s, now[s]!));
  }

  /// The channel was built again and counts from zero.
  void _restarted() => _read = const {};
}

/// The ledger of something a provider reads: (course id, a name for it). The provider reads through [HintLedger.during], the screens
/// that listen for hints pass it to [listenCourseChanged].
final hintLedgerProvider = Provider.family<HintLedger, (String, String)>((ref, key) => HintLedger(ref.container, key.$1));

/// The key under which [owner]'s waiting read of [what] is known to [spreadChanged].
String courseReadKey(String courseId, String what, Object owner) => '$courseId/$what/${identityHashCode(owner)}';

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

/// A screen that is costly to read (the attendance summary, the stats tab) says how seldom: [listenCourseChanged]'s `minInterval` is
/// the least time between two of its reads. A hint inside it is kept (one only) and read when the time is up, so the last word always
/// arrives. Tests set this to return zero (flutter_test_config.dart), or use it to test the wait itself.
@visibleForTesting
Duration Function(Duration) liveMinInterval = (d) => d;

/// [liveMinInterval] for a screen that keeps its own reader (`ChangedReader.gap`).
Duration leastBetweenReads(Duration min) => liveMinInterval(min);

/// key -> whether a hint came while the interval was running.
final _cooling = <String, bool>{};

void _throttled(String key, Duration min, void Function() run) {
  final wait = liveMinInterval(min);
  if (wait == Duration.zero) return run();
  if (_cooling.containsKey(key)) {
    _cooling[key] = true;
    return;
  }
  _cooling[key] = false;
  run();
  Timer(wait, () {
    final again = _cooling.remove(key) ?? false;
    if (again) _throttled(key, min, run);
  });
}

final _owed = <String, Map<String, int>>{};

void _onChanged(
  Object owner,
  String courseId,
  String scope,
  int? prev,
  int? next,
  void Function() reload,
  bool Function()? active,
  Duration? minInterval,
  HintLedger? ledger,
  String? readKey,
) {
  if (next == null || (prev != null && next < prev)) ledger?._restarted();
  if (next == null || next == prev || (ledger?.covers(scope, next) ?? false)) return;
  final key = courseReadKey(courseId, readKey ?? scope, owner);
  // The newest hint each scope is waiting to read, until one read answers them all.
  if (ledger != null) (_owed[key] ??= {})[scope] = next;
  void read() => spreadChanged(key, () {
    final owed = _owed.remove(key) ?? const <String, int>{};
    if (active != null && !active()) return;
    // The screen read everything meanwhile (its own save, a pull to refresh): nothing is left to ask for.
    if (ledger != null && owed.isNotEmpty && owed.entries.every((e) => ledger.covers(e.key, e.value))) return;
    reload();
  });
  if (minInterval == null) {
    read();
  } else {
    _throttled(key, minInterval, read);
  }
}

/// Call from `build()` of a ConsumerWidget / ConsumerState: [reload] runs once (spread over 0..2 s) after each `course.changed` of
/// [scope] for this course. A scope or course the socket has not heard of costs nothing. [active] (optional) says whether the
/// screen still wants it (`() => mounted`). [minInterval]: the least time between two reads (see [liveMinInterval]).
/// [ledger]: skips a hint the screen's own read already covers. [readKey]: scopes given the same one share a waiting read (one write
/// may send two). [onlyId]: a hint that names another row is not about this screen (one that names none is about anything).
void listenCourseChanged(
  WidgetRef ref,
  String courseId,
  String scope,
  void Function() reload, {
  bool Function()? active,
  Duration? minInterval,
  HintLedger? ledger,
  String? readKey,
  String? onlyId,
}) {
  ref.listen<int?>(liveProvider(courseId).select((s) => s.changedRevision[scope]), (prev, next) {
    // Only a hint heard one by one says whose it is: several while the page was covered leave just the last one's id.
    if (onlyId != null && next != null && next == (prev ?? 0) + 1) {
      final named = ref.read(liveProvider(courseId)).changedId[scope] ?? '';
      if (named.isNotEmpty && named != onlyId) return;
    }
    _onChanged(ref, courseId, scope, prev, next, reload, active, minInterval, ledger, readKey);
  });
}

/// The same inside a provider / notifier (`build()`): the listener goes when the provider does.
void listenCourseChangedRef(Ref ref, String courseId, String scope, void Function() reload, {Duration? minInterval, String? readKey}) {
  ref.listen<int?>(liveProvider(courseId).select((s) => s.changedRevision[scope]), (prev, next) {
    _onChanged(ref, courseId, scope, prev, next, reload, () => ref.mounted, minInterval, null, readKey);
  });
}
