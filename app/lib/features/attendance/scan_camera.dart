import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Why the camera gives no picture; the code can always be typed.
enum CameraProblem {
  /// The person (or a policy) said no.
  denied,

  /// Another app or tab holds it.
  busy,

  /// No camera, a browser without camera access, or a page not served over HTTPS.
  unavailable,
}

/// The rear camera reading QR codes, for the check-in screen; tests put a fake in [attendanceCameraProvider].
abstract class ScanCamera {
  /// Turns it on (the system asks for permission the first time); null once the picture runs.
  Future<CameraProblem?> start();

  /// The text of every QR in view, again for each frame it is read in.
  Stream<String> get codes;

  /// The picture; it must be on screen for [start] to finish.
  Widget preview();

  /// Lets go of the camera, also while [start] is still waiting.
  Future<void> dispose();
}

/// What this device offers for reading the projector's QR.
class AttendanceCamera {
  const AttendanceCamera({required this.available, required this.autoStart, required this.open});

  /// None: only the code can be typed.
  static const none = AttendanceCamera(available: false, autoStart: false, open: _none);
  static ScanCamera _none() => throw UnsupportedError('no camera');

  final bool available;

  /// Phones and tablets open the camera by themselves; laptops and desktops only from the button.
  final bool autoStart;
  final ScanCamera Function() open;
}

/// Phones and tablets, in the App and in the browser. There [defaultTargetPlatform] is the operating system the browser
/// runs on, and Flutter already tells an iPad (whose Safari says "Mac") by its touch points; a Windows laptop with a
/// touch screen stays Windows.
bool isHandheld(TargetPlatform platform) => platform == TargetPlatform.iOS || platform == TargetPlatform.android;

final attendanceCameraProvider = Provider<AttendanceCamera>((ref) {
  final handheld = isHandheld(defaultTargetPlatform);
  // A Mac's camera opens from the button only; mobile_scanner has no Windows version, so the code is typed there.
  final mac = !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  return AttendanceCamera(available: kIsWeb || handheld || mac, autoStart: handheld, open: _MobileScannerCamera.new);
});

/// The camera could not be used once: it is not opened by itself again until the app restarts or the button gets it
/// going, so nobody is asked for permission over and over.
final cameraTroubleProvider = NotifierProvider<CameraTrouble, bool>(CameraTrouble.new);

class CameraTrouble extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

class _MobileScannerCamera implements ScanCamera {
  _MobileScannerCamera() {
    // Browsers without their own QR reader load one from this origin: the package's default is a CDN, which the CSP
    // blocks (scripts/build-site.sh puts it there).
    if (kIsWeb) MobileScannerPlatform.instance.setBarcodeLibraryScriptUrl('/zxing/reader.js');
  }

  final _controller = MobileScannerController(
    autoStart: false,
    facing: CameraFacing.back,
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.normal,
  );

  @override
  Stream<String> get codes => _controller.barcodes.map((c) => c.barcodes.firstOrNull?.rawValue ?? '').where((v) => v.isNotEmpty);

  @override
  Widget preview() => MobileScanner(
    controller: _controller,
    // The check-in screen closes and reopens it with the app's lifecycle itself.
    useAppLifecycleState: false,
    errorBuilder: (_, _) => const SizedBox.shrink(),
    placeholderBuilder: (_) => const SizedBox.shrink(),
  );

  @override
  Future<CameraProblem?> start() async {
    try {
      await _controller.start();
    } on MobileScannerException catch (e) {
      return cameraProblemOf(e);
    } on Object {
      return CameraProblem.unavailable;
    }
    final e = _controller.value.error;
    return e == null ? null : cameraProblemOf(e);
  }

  @override
  Future<void> dispose() => _controller.dispose();
}

/// Browsers report a camera held by another app only in the error's text.
@visibleForTesting
CameraProblem cameraProblemOf(MobileScannerException e) => switch (e.errorCode) {
  MobileScannerErrorCode.permissionDenied => CameraProblem.denied,
  _ when RegExp('NotReadableError|AbortError|TrackStartError').hasMatch(e.errorDetails?.message ?? '') => CameraProblem.busy,
  _ => CameraProblem.unavailable,
};
