import 'dart:math' show min;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Without a sign of the student for this long the active question gets no more time (exam integrity spec).
const examIdleAfter = Duration(seconds: 60);

/// Typing that rests this long is one change; what follows is another.
const examTypingRests = Duration(seconds: 2);

/// What the API takes: questions in one report, and the time (ms) and changes of one.
const _mostItems = 100;
const _mostMs = 86400000;
const _mostChanges = 100000;

/// Milliseconds on a clock that is never set, from now on.
int Function() stopwatchMs() {
  final w = Stopwatch()..start();
  return () => w.elapsedMilliseconds;
}

/// Makes the one of a paper that begins to be monitored. Tests give one with a clock of their own.
final examItemActivityProvider = Provider<ExamItemActivity Function()>((ref) => ExamItemActivity.new);

/// About how long each question of a paper was worked on, and how often its answer changed: running totals, recorded only.
///
/// The time goes to the active question while this is [running], up to [examIdleAfter] after the last sign of the student.
/// It is counted when something happens or is asked for, never by a timer, so a device that slept adds a minute at most.
class ExamItemActivity {
  ExamItemActivity({int Function()? elapsed}) : _elapsed = elapsed ?? stopwatchMs();

  final int Function() _elapsed;
  final Map<String, ({int ms, int changes})> _totals = {};

  bool _running = false;
  String? _active;

  /// The last sign of the student, and up to when the time is counted.
  int _sign = 0;
  int _counted = 0;

  /// The question being typed in, and when last.
  String? _typing;
  int _typedAt = 0;

  /// The student is at this question (null: at none).
  void active(String? itemId) {
    _count();
    if (itemId != _active) _typing = null;
    _active = itemId;
    _sign = _counted;
  }

  /// The answer to it changed at one stroke: a choice, a point, a picture.
  void changed(String itemId) {
    active(itemId);
    _typing = null;
    _add(itemId, changes: 1);
  }

  /// A picture picked for it earlier is in the answer: a change, but no sign of the student, who may be elsewhere by now.
  void arrived(String itemId) => _add(itemId, changes: 1);

  /// Something was typed into the answer to it: one change until it rests ([examTypingRests]).
  void typed(String itemId) {
    final now = _elapsed();
    final goesOn = _typing == itemId && now - _typedAt < examTypingRests.inMilliseconds;
    goesOn ? active(itemId) : changed(itemId);
    _typing = itemId;
    _typedAt = now;
  }

  /// The paper is monitored and in view.
  set running(bool on) {
    _count();
    _running = on;
  }

  /// As the API's `items` event has them.
  List<Map<String, Object?>> totals() {
    _count();
    return [
      for (final MapEntry(:key, :value) in _totals.entries.take(_mostItems)) {'item_id': key, 'ms': value.ms, 'changes': value.changes},
    ];
  }

  Map<String, Object?> toJson() {
    _count();
    return {
      for (final MapEntry(:key, :value) in _totals.entries) key: [value.ms, value.changes],
    };
  }

  /// Goes on from what [toJson] gave before a reload; what has been counted since is added.
  void restore(Map<String, dynamic> j) {
    final since = Map.of(_totals);
    _totals.clear();
    for (final MapEntry(:key, :value) in j.entries) {
      if (value case [final num ms, final num changes]) {
        _add(key, ms: ms.clamp(0, _mostMs).toInt(), changes: changes.clamp(0, _mostChanges).toInt());
      }
    }
    for (final MapEntry(:key, :value) in since.entries) {
      _add(key, ms: value.ms, changes: value.changes);
    }
  }

  /// The time since the last count goes to the active question.
  void _count() {
    final now = _elapsed();
    final id = _active;
    if (_running && id != null) _add(id, ms: min(now, _sign + examIdleAfter.inMilliseconds) - _counted);
    _counted = now;
  }

  void _add(String id, {int ms = 0, int changes = 0}) {
    if (ms <= 0 && changes <= 0) return;
    final t = _totals[id] ?? (ms: 0, changes: 0);
    _totals[id] = (ms: min(t.ms + (ms > 0 ? ms : 0), _mostMs), changes: min(t.changes + changes, _mostChanges));
  }
}
