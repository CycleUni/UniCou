import 'package:flutter/foundation.dart';

import 'monitor_signals.dart';

/// Native builds have no browser: nothing to listen to.
void Function() listenBrowserSignals(void Function(MonitorSignal) report) => () {};

/// Whether the page is in full screen now, kept up to date; always false without a browser.
final ValueListenable<bool> browserFullscreen = ValueNotifier(false);

/// Whether this browser has a full screen at all (Safari on an iPhone has none).
bool get browserFullscreenSupported => false;

/// Asks the browser for full screen; must run inside a tap. False without a browser.
bool enterBrowserFullscreen() => false;
