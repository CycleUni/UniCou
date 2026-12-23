import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'projector_platform_base.dart';

ProjectorPlatform createProjectorPlatform() => NativeProjectorPlatform();

/// iOS and Android: `SystemChrome` hides the bars (immersive sticky); the screen is kept on by a small channel to
/// the runner (`FLAG_KEEP_SCREEN_ON` / `isIdleTimerDisabled`), so no plugin is needed. macOS and Windows: the same channel
/// also takes the window in and out of full screen, by the F key and the button only, as in a browser. In tests the
/// missing channel is swallowed.
class NativeProjectorPlatform implements ProjectorPlatform {
  static const _channel = MethodChannel('com.cycleuni.unicou/projector');

  bool _immersive = false;

  /// Desktop: this page took the window full screen, so leaving it gives the window back.
  bool _enteredFullscreen = false;

  /// Projector pages on the stack: a results page opened over the slides must not bring the bars back.
  int _pages = 0;

  /// Bumped on every enter: an exit still awaiting the platform when the teacher re-enters must not
  /// then turn the new page's keep-awake or immersive mode back off.
  int _generation = 0;

  @override
  bool get isMobile => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get canFullscreen => isMobile || _isDesktop;

  bool get _isDesktop => defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.windows;

  @override
  Future<void> enter() async {
    if (!canFullscreen) return;
    _generation++;
    if (_pages++ > 0) return;
    await _keepAwake(true);
    if (isMobile) await _setImmersive(true);
  }

  @override
  Future<void> exit() async {
    if (!canFullscreen || _pages == 0 || --_pages > 0) return;
    final generation = _generation;
    if (isMobile) {
      await _setImmersive(false);
    } else if (_enteredFullscreen) {
      _enteredFullscreen = false;
      await _setWindowFullscreen(false);
    }
    // Re-entered meanwhile: the new page owns the screen; do not turn its keep-awake back off.
    if (generation != _generation) return;
    await _keepAwake(false);
  }

  @override
  Future<void> toggleFullscreen() async {
    if (isMobile) return _setImmersive(!_immersive);
    if (!_isDesktop) return;
    // Asked each time: the window's own button and the system's keys change it too.
    final on = !await _isWindowFullscreen();
    _enteredFullscreen = on;
    await _setWindowFullscreen(on);
  }

  Future<bool> _isWindowFullscreen() async {
    try {
      return await _channel.invokeMethod<bool>('isFullscreen') ?? false;
    } on Object {
      return false;
    }
  }

  Future<void> _setWindowFullscreen(bool on) async {
    try {
      await _channel.invokeMethod<void>('setFullscreen', on);
    } on Object {
      // No runner support: the window stays as it is.
    }
  }

  Future<void> _setImmersive(bool on) async {
    _immersive = on;
    try {
      // Leaving: edge-to-edge, the mode Android 15+ enforces for this targetSdk, so the bars come back transparent over
      // the app as before; manual mode is the legacy non-edge-to-edge layout.
      await SystemChrome.setEnabledSystemUIMode(on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    } on Object {
      // Best effort.
    }
  }

  Future<void> _keepAwake(bool on) async {
    try {
      await _channel.invokeMethod<void>('keepAwake', on);
    } on Object {
      // No runner support (tests, an old build): the screen may sleep, nothing else.
    }
  }
}
