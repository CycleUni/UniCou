import 'package:flutter/foundation.dart';

/// How many dialogs, sheets and menus are open. A button whose handler opened one (a confirmation, a picker) waits
/// quietly beneath it instead of spinning; [trackOverlay] wraps the call that shows it.
final ValueNotifier<int> overlayDepth = ValueNotifier(0);

Future<T> trackOverlay<T>(Future<T> shown) {
  overlayDepth.value++;
  return shown.whenComplete(() => overlayDepth.value--);
}
