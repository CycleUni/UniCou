/// The browser's side of the exam monitor (SDD §22.28): clipboard use and leaving the full screen the exam asked for,
/// reported as [MonitorSignal]s, and the full screen itself. Nothing on native builds (`monitor_browser_stub.dart`).
library;

export 'monitor_browser_stub.dart' if (dart.library.js_interop) 'monitor_browser_web.dart';
