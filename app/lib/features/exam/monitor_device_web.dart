import 'package:web/web.dart' as web;

/// The browser's user agent and touch points, read on the device only to pick the OS and browser families
/// (T-EXAM-12, SDD §22.30); the string itself is never sent.
({String userAgent, int maxTouchPoints})? browserHints() =>
    (userAgent: web.window.navigator.userAgent, maxTouchPoints: web.window.navigator.maxTouchPoints);
