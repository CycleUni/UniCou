import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'monitor_signals.dart';

/// Listens to the page for copy, cut and paste (the action only, never what was copied) and for leaving the full
/// screen it had entered, and calls [report]. Returns the function that stops listening. Record only: nothing is
/// prevented.
void Function() listenBrowserSignals(void Function(MonitorSignal) report) {
  final stops = <void Function()>[];
  void on(String type, void Function() fn) {
    final js = ((web.Event _) => fn()).toJS;
    web.document.addEventListener(type, js);
    stops.add(() => web.document.removeEventListener(type, js));
  }

  on('copy', () => report(MonitorSignal.copy));
  on('cut', () => report(MonitorSignal.cut));
  on('paste', () => report(MonitorSignal.paste));
  // Entering fires the same event: only a change from full screen to none is leaving it.
  var full = web.document.fullscreenElement != null;
  on('fullscreenchange', () {
    final now = web.document.fullscreenElement != null;
    if (full && !now) report(MonitorSignal.fullscreenExit);
    full = now;
  });
  return () {
    for (final s in stops) {
      s();
    }
  };
}

final ValueNotifier<bool> _fullscreen = () {
  final n = ValueNotifier(web.document.fullscreenElement != null);
  web.document.addEventListener('fullscreenchange', ((web.Event _) => n.value = web.document.fullscreenElement != null).toJS);
  return n;
}();

/// Whether the page is in full screen now, kept up to date.
ValueListenable<bool> get browserFullscreen => _fullscreen;

/// Whether this browser has a full screen at all (Safari on an iPhone has none).
bool get browserFullscreenSupported => web.document.fullscreenEnabled;

/// Asks the browser for full screen; must run inside a tap (user activation). False when the browser has none (an
/// iPhone's Safari) or refuses.
bool enterBrowserFullscreen() {
  final root = web.document.documentElement;
  if (root == null || !browserFullscreenSupported) return false;
  root.requestFullscreen().toDart.ignore();
  return true;
}
