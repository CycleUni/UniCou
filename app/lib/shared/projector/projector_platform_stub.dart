import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'projector_platform_base.dart';

ProjectorPlatform createProjectorPlatform() => NativeProjectorPlatform();

/// iOS and Android: `SystemChrome` hides the bars (immersive sticky); the screen is kept on by a small channel to
/// the runner (`FLAG_KEEP_SCREEN_ON` / `isIdleTimerDisabled`), so no plugin is needed. Desktop builds are not
/// targets: everything is a no-op there, and in tests the missing channel is swallowed.
class NativeProjectorPlatform implements ProjectorPlatform {
  static const _channel = MethodChannel('com.cycleuni.unicou/projector');

  bool _immersive = false;

  /// Projector pages on the stack: a results page opened over the slides must not bring the bars back.
  int _pages = 0;

  /// Bumped on every enter: an exit still awaiting the platform when the teacher re-enters must not
  /// then turn the new page's keep-awake or immersive mode back off.
  int _generation = 0;

  @override
  bool get isMobile => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get canFullscreen => isMobile;

  @override
  Future<void> enter() async {
    if (!isMobile) return;
    _generation++;
    if (_pages++ > 0) return;
    await _keepAwake(true);
    await _setImmersive(true);
  }

  @override
  Future<void> exit() async {
    if (!isMobile || _pages == 0 || --_pages > 0) return;
    final generation = _generation;
    await _setImmersive(false);
    // Re-entered meanwhile: the new page owns the screen; do not turn its keep-awake back off.
    if (generation != _generation) return;
    await _keepAwake(false);
  }

  @override
  Future<void> toggleFullscreen() async {
    if (!isMobile) return;
    await _setImmersive(!_immersive);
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
