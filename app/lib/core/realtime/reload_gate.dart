import 'dart:async';

/// Reads again what the live channel said has changed, without one read per answer: a class answering is a change every
/// half second for minutes. The first change reads at once; the ones after it share one read per [gap], the last of them
/// always followed by a read. The numbers people watch come over the channel itself and do not wait for this.
class ReloadGate {
  ReloadGate(this._load, {this.gap = const Duration(seconds: 3), Duration? steadyGap}) : steadyGap = steadyGap ?? gap;

  /// Must not throw: a failed read keeps what is shown and the next change reads again.
  final Future<void> Function() _load;
  final Duration gap;

  /// The gap once changes went on through a whole one.
  final Duration steadyGap;

  Timer? _rest;
  bool _loading = false;
  bool _dirty = false;
  bool _again = false;
  bool _disposed = false;
  bool _steady = false;
  bool _paused = false;

  /// Nobody sees the result (another page covers this one): nothing is read, and what changed meanwhile is one read afterwards.
  set paused(bool value) {
    if (_paused == value || _disposed) return;
    _paused = value;
    if (!value && _dirty && !_loading) unawaited(now());
  }

  /// Something changed.
  void poke() {
    if (_loading || _rest != null) {
      _dirty = true;
    } else {
      unawaited(now());
    }
  }

  /// Reads without waiting for the gap (the teacher did something, or the phase moved). During a read: once more after it.
  Future<void> now() {
    _steady = false;
    return _read();
  }

  Future<void> _read() async {
    _rest?.cancel();
    _rest = null;
    _dirty = true;
    if (_paused) return;
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      do {
        _again = false;
        _dirty = false;
        await _load();
      } while (_again && !_disposed);
    } finally {
      _loading = false;
      if (!_disposed) {
        _rest = Timer(_steady ? steadyGap : gap, () {
          _rest = null;
          _steady = _dirty;
          if (_dirty) unawaited(_read());
        });
      }
    }
  }

  void dispose() {
    _disposed = true;
    _rest?.cancel();
  }
}
