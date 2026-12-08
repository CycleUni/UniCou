import 'package:flutter/foundation.dart';

import 'monitor_device_stub.dart' if (dart.library.js_interop) 'monitor_device_web.dart';

/// Device type sent with proctoring events (T-EXAM-12, SDD §22.30): the client plus OS and browser families.
/// Only these enum values leave the device — never the user agent, model or version.
typedef MonitorDeviceType = ({String client, String os, String? browser});

/// OS family out of a browser user agent. iPadOS 13+ reports itself as a Mac; touch points tell them apart.
String monitorOsOf(String ua, {int maxTouchPoints = 0}) {
  final u = ua.toLowerCase();
  if (u.contains('iphone') || u.contains('ipad') || u.contains('ipod')) return 'ios';
  if (u.contains('macintosh') || u.contains('mac os x')) return maxTouchPoints > 1 ? 'ios' : 'macos';
  if (u.contains('android')) return 'android';
  if (u.contains('cros')) return 'chromeos';
  if (u.contains('windows')) return 'windows';
  if (u.contains('linux') || u.contains('x11')) return 'linux';
  return 'other';
}

/// Browser family out of a user agent. Order matters: Edge, Opera and Samsung Internet carry "Chrome",
/// Chrome carries "Safari", and iOS browsers carry their own tokens (CriOS, FxiOS, EdgiOS).
String monitorBrowserOf(String ua) {
  final u = ua.toLowerCase();
  if (u.contains('edg/') || u.contains('edga/') || u.contains('edgios/')) return 'edge';
  if (u.contains('opr/') || u.contains('opera') || u.contains('opt/')) return 'opera';
  if (u.contains('samsungbrowser/')) return 'samsung';
  if (u.contains('firefox/') || u.contains('fxios/')) return 'firefox';
  if (u.contains('chrome/') || u.contains('crios/') || u.contains('chromium/')) return 'chrome';
  if (u.contains('safari/')) return 'safari';
  return 'other';
}

/// This device's type: on the Web from the browser itself, in the App from the platform.
MonitorDeviceType monitorDeviceType() {
  final hints = kIsWeb ? browserHints() : null;
  if (hints != null) {
    return (
      client: 'web',
      os: monitorOsOf(hints.userAgent, maxTouchPoints: hints.maxTouchPoints),
      browser: monitorBrowserOf(hints.userAgent),
    );
  }
  return switch (defaultTargetPlatform) {
    TargetPlatform.iOS => (client: 'ios', os: 'ios', browser: null),
    TargetPlatform.android => (client: 'android', os: 'android', browser: null),
    _ => (client: 'other', os: 'other', browser: null),
  };
}

/// "Web · Windows · Chrome", "iOS App", "Android App" (product names, the same in every language; as the
/// export's 裝置類型 column).
String monitorDeviceLabel({String? client, String? os, String? browser}) {
  const osNames = {'windows': 'Windows', 'macos': 'macOS', 'linux': 'Linux', 'chromeos': 'ChromeOS', 'ios': 'iOS', 'android': 'Android'};
  const browserNames = {
    'chrome': 'Chrome',
    'edge': 'Edge',
    'firefox': 'Firefox',
    'safari': 'Safari',
    'opera': 'Opera',
    'samsung': 'Samsung Internet',
  };
  return switch (client) {
    'ios' => 'iOS App',
    'android' => 'Android App',
    'web' => ['Web', ?osNames[os], ?browserNames[browser]].join(' · '),
    _ => '—',
  };
}
