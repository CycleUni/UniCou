import 'package:flutter/foundation.dart';

import 'monitor_signals.dart';

/// Native builds have no browser: nothing to listen to.
void Function() listenBrowserSignals(void Function(MonitorSignal) report, {required String paper}) => () {};

/// Makes a print of the page show [text] alone; returns the function that ends it.
void Function() blankPrint(String text) => () {};

/// Whether the page has the focus; without a browser the App's lifecycle says it all.
bool browserPageFocused() => true;

/// Calls [fn] whenever the browser window gets the focus. Returns the function that stops it.
void Function() listenBrowserFocus(void Function() fn) => () {};

/// Marks [tab] as open in this browser until the returned function is called or the page is gone.
void Function() holdBrowserTab(String tab) => () {};

/// Whether some tab holds [tab] ([holdBrowserTab]).
Future<bool> browserTabOpen(String tab) async => false;

/// Whether the page is in full screen now, kept up to date; always false without a browser.
final ValueListenable<bool> browserFullscreen = ValueNotifier(false);

/// Whether this browser has a full screen at all (Safari on an iPhone has none).
bool get browserFullscreenSupported => false;

/// Asks the browser for full screen; must run inside a tap. False without a browser.
Future<bool> enterBrowserFullscreen() async => false;
