import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'projector_platform_base.dart';

ProjectorPlatform createProjectorPlatform() => WebProjectorPlatform();

/// Browser: the Fullscreen API (needs a user gesture, so the F key and the button, never on its own) and the
/// Screen Wake Lock API, taken again when the tab comes back to the front (the browser drops it when hidden).
/// A browser without either just does without.
class WebProjectorPlatform implements ProjectorPlatform {
  web.WakeLockSentinel? _lock;
  bool _wantAwake = false;
  bool _enteredFullscreen = false;

  /// Projector pages on the stack: a results page opened over the slides must not end their full screen.
  int _pages = 0;

  /// Bumped on every enter: an exit still awaiting the wake-lock release when the teacher re-enters
  /// must not then exit the new page's full screen or clear its flag.
  int _generation = 0;
  late final JSFunction _onVisibility = (() {
    if (_wantAwake && web.document.visibilityState == 'visible') _acquire();
  }).toJS;

  @override
  bool get isMobile => false;

  @override
  bool get canFullscreen => web.document.fullscreenEnabled;

  @override
  Future<void> enter() async {
    _generation++;
    if (_pages++ > 0) return;
    _wantAwake = true;
    web.document.addEventListener('visibilitychange', _onVisibility);
    await _acquire();
  }

  @override
  Future<void> exit() async {
    if (_pages == 0 || --_pages > 0) return;
    final generation = _generation;
    _wantAwake = false;
    web.document.removeEventListener('visibilitychange', _onVisibility);
    final lock = _lock;
    _lock = null;
    try {
      await lock?.release().toDart;
    } on Object {
      // Already released.
    }
    // Re-entered while releasing: the new page owns the screen now; leave its full screen alone.
    if (generation != _generation) return;
    if (_enteredFullscreen && web.document.fullscreenElement != null) {
      try {
        await web.document.exitFullscreen().toDart;
      } on Object {
        // Not in full screen any more.
      }
    }
    _enteredFullscreen = false;
  }

  @override
  Future<void> toggleFullscreen() async {
    try {
      if (web.document.fullscreenElement != null) {
        await web.document.exitFullscreen().toDart;
      } else if (canFullscreen) {
        await web.document.documentElement?.requestFullscreen().toDart;
        _enteredFullscreen = true;
      }
    } on Object {
      // Refused (no gesture, an iframe without permission): stay as we are.
    }
  }

  Future<void> _acquire() async {
    if (!web.window.navigator.has('wakeLock')) return;
    try {
      _lock = await web.window.navigator.wakeLock.request('screen').toDart;
    } on Object {
      // Denied (battery saver, hidden tab): the screen may sleep.
    }
  }
}
