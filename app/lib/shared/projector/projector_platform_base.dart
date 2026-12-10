/// What the projector asks of the device: stay awake, go full screen. One implementation per platform
/// (`projector_platform_stub.dart` for the native apps, `projector_platform_web.dart` for the browser); every
/// call is best effort and fails silently, as the classroom must never see an error for a missing capability.
abstract class ProjectorPlatform {
  /// A phone or tablet app (so a portrait screen is worth a hint to turn it).
  bool get isMobile;

  /// Whether [toggleFullscreen] does anything here.
  bool get canFullscreen;

  /// Entering a projector page: keep the screen on (and, on a phone or tablet, hide the system bars).
  Future<void> enter();

  /// Leaving it: everything back as it was.
  Future<void> exit();

  Future<void> toggleFullscreen();
}
