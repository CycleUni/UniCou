import 'dart:async';

/// Reads again what the live channel said has changed, without one read per answer: a class answering is a change every
/// half second for minutes. The first change reads at once; the ones after it share one read per [gap], the last of them
/// always followed by a read. The numbers people watch come over the channel itself and do not wait for this.
class ReloadGate {
  ReloadGate(this._load, {this.gap = const Duration(seconds: 3)});

  /// Must not throw: a failed read keeps what is shown and the next change reads again.
  final Future<void> Function() _load;
  final Duration gap;

  Timer? _rest;
  bool _loading = false;
  bool _dirty = false;
  bool _again = false;
  bool _disposed = false;

  /// Something changed.
  void poke() {
    if (_loading || _rest != null) {
      _dirty = true;
    } else {
      unawaited(now());
    }
  }

  /// Reads without waiting for the gap (the teacher did something, or the phase moved). During a read: once more after it.
  Future<void> now() async {
    _rest?.cancel();
    _rest = null;
    _dirty = true;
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
        _rest = Timer(gap, () {
          _rest = null;
          if (_dirty) unawaited(now());
        });
      }
    }
  }

  void dispose() {
    _disposed = true;
    _rest?.cancel();
  }
}
