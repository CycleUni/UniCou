/// The browser's side of the exam monitor (SDD §22.28): clipboard use, drops, printing, several screens and leaving the
/// full screen the exam asked for, reported as [MonitorSignal]s, the full screen itself and the blank print. Nothing on
/// native builds (`monitor_browser_stub.dart`).
library;

export 'monitor_browser_stub.dart' if (dart.library.js_interop) 'monitor_browser_web.dart';
