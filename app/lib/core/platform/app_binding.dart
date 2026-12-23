import 'dart:ui' show ViewFocusEvent;

import 'package:flutter/widgets.dart';

/// The framework's binding, except that a focus change of the view waits for the first layout. A browser focuses the page
/// as soon as the first widgets are built; looking for the first focusable one then reads sizes that are not there yet, and
/// every page load logged "RenderBox was not laid out".
class AppBinding extends WidgetsFlutterBinding {
  AppBinding() {
    addPostFrameCallback((_) {
      _laidOut = true;
      final waiting = _waiting;
      _waiting = null;
      if (waiting != null) handleViewFocusChanged(waiting);
    });
  }

  static void ensureInitialized() => AppBinding();

  bool _laidOut = false;
  ViewFocusEvent? _waiting;

  @override
  void handleViewFocusChanged(ViewFocusEvent event) {
    if (_laidOut) {
      super.handleViewFocusChanged(event);
    } else {
      _waiting = event;
    }
  }
}
