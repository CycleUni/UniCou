import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/network/retry_policy.dart';
import 'stats_models.dart';

/// Least wait between reads while the backend computes, and how many in a row before only the button asks again.
const statsMinPoll = Duration(seconds: 3);
const statsMaxPolls = 10;

typedef StatsFetcher<T> = Future<StatsFetch<T>> Function(String? cursor);

/// Loads every page of a stats table (sorting needs all rows). A 202 "computing" answer schedules a
/// poll after `retry_after` seconds (SDD §12.2 #6); [retryNow] skips the wait. A failed page keeps the
/// rows loaded so far and resumes from its cursor.
class StatsController<T> extends ChangeNotifier {
  StatsController(this._fetch, {required this.idOf});

  StatsFetcher<T> _fetch;

  /// Row identity: pages are de-duplicated by it.
  final String Function(T) idOf;

  final List<T> items = [];

  /// `closed_sessions` / `roster_count` from the latest page.
  int? total;
  Object? error;
  bool loading = false;

  /// Seconds until the next poll while the backend computes (0: no more by itself, see [statsMaxPolls]); null otherwise.
  int? computingSeconds;

  String? _cursor;
  bool _done = false;
  bool _started = false;
  Timer? _poll;

  /// "Still computing" answers since the last button press.
  int _computed = 0;
  int _generation = 0;

  bool get done => _done;
  bool get isComputing => computingSeconds != null;
  bool get isInitialLoad => !_started && error == null && !isComputing;

  /// Swap the query (e.g. the chapter filter) and start over.
  void setFetcher(StatsFetcher<T> fetch) {
    _fetch = fetch;
    reload();
  }

  Future<void> reload() {
    _generation++;
    _poll?.cancel();
    _computed = 0;
    items.clear();
    total = null;
    error = null;
    computingSeconds = null;
    loading = false;
    _cursor = null;
    _done = false;
    _started = false;
    notifyListeners();
    return _load();
  }

  /// Reads every page again into a side list and swaps it in when all of it arrived: the table on screen stays as it is meanwhile
  /// (no spinner, no empty flash). Does nothing before the first load, while one runs (it reads fresh data anyway), after an error,
  /// or when the server says "computing"; a failed read keeps the old rows.
  Future<void> refreshQuietly() async {
    if (loading || !_started || error != null) return;
    final gen = _generation;
    final fresh = <T>[];
    final seen = <String>{};
    String? cursor;
    int? count;
    try {
      while (true) {
        final sent = cursor;
        final r = await _fetch(sent);
        if (gen != _generation) return;
        if (r is! StatsReady<T>) return;
        fresh.addAll(r.items.where((x) => seen.add(idOf(x))));
        count = r.total ?? count;
        cursor = r.nextCursor;
        if (cursor == null || cursor == sent) break;
      }
    } on Object {
      return;
    }
    if (gen != _generation) return;
    items
      ..clear()
      ..addAll(fresh);
    total = count ?? total;
    _cursor = null;
    _done = true;
    notifyListeners();
  }

  /// Poll right away (computing view's button) or retry a failed page.
  Future<void> retryNow() {
    _poll?.cancel();
    _computed = 0;
    return _load();
  }

  /// The next poll, unless nobody is looking then: it waits again, without a request.
  void _wait(int gen, Duration wait) => _poll = Timer(withJitter(wait), () {
    if (gen != _generation) return;
    autoRetryAllowed() ? unawaited(_load()) : _wait(gen, wait);
  });

  Future<void> _load() async {
    if (loading || _done) return;
    final gen = _generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      while (!_done) {
        final sent = _cursor;
        final r = await _fetch(sent);
        if (gen != _generation) return;
        switch (r) {
          case StatsComputing(:final retryAfter):
            _computed++;
            if (_computed >= statsMaxPolls) {
              // Still not ready: stop asking, the view keeps its button.
              computingSeconds = 0;
              return;
            }
            // Never faster than [statsMinPoll], and slower the longer it takes.
            final wait = math.max(retryAfter, statsMinPoll.inSeconds * _computed);
            computingSeconds = wait;
            _wait(gen, Duration(seconds: wait));
            return;
          case StatsReady(items: final rows, :final nextCursor, total: final t):
            computingSeconds = null;
            _started = true;
            final seen = {for (final x in items) idOf(x)};
            items.addAll(rows.where((x) => seen.add(idOf(x))));
            total = t ?? total;
            _cursor = nextCursor;
            // A cursor that comes back unchanged would loop forever: treat it as the end.
            _done = nextCursor == null || nextCursor == sent;
        }
      }
    } on Object catch (e) {
      if (gen == _generation) error = e;
    } finally {
      if (gen == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _poll?.cancel();
    super.dispose();
  }
}
