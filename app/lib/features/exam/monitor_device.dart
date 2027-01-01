import 'package:flutter/foundation.dart';

import '../../l10n/gen/app_localizations.dart';
import 'monitor_device_stub.dart' if (dart.library.js_interop) 'monitor_device_web.dart';

/// Device type sent with proctoring events (T-EXAM-12, SDD §22.30): the client plus OS and browser families.
/// Only these enum values leave the device — never the user agent, model or version.
typedef MonitorDeviceType = ({String client, String os, String? browser});

/// The macOS or Windows App, whose window can lose the focus and stay in view, as a browser's can.
bool monitorDesktopApp(MonitorDeviceType d) => d.client == 'other' && const {'macos', 'windows'}.contains(d.os);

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
    // The desktop apps: the API has no client of their own for them, so the system tells them apart.
    TargetPlatform.macOS => (client: 'other', os: 'macos', browser: null),
    TargetPlatform.windows => (client: 'other', os: 'windows', browser: null),
    _ => (client: 'other', os: 'other', browser: null),
  };
}

/// "Web · Windows · Chrome", "iOS App", "macOS App" in the viewer's locale, rendered from the stored
/// family codes (the server returns codes, never a label). Client, OS and browser families are product
/// names, spelled the same in Chinese and English, so the locales differ in the unknown-device fallback
/// and the list join. An unknown OS or browser family (`other`, or a code this build does not know) is
/// left out rather than shown raw; an unknown client falls back to the localized unknown label.
String monitorDeviceLabel(AppLocalizations l10n, {String? client, String? os, String? browser}) {
  final osNames = {
    'windows': l10n.examMonitorDeviceOsWindows,
    'macos': l10n.examMonitorDeviceOsMacos,
    'linux': l10n.examMonitorDeviceOsLinux,
    'chromeos': l10n.examMonitorDeviceOsChromeos,
    'ios': l10n.examMonitorDeviceOsIos,
    'android': l10n.examMonitorDeviceOsAndroid,
  };
  final browserNames = {
    'chrome': l10n.examMonitorDeviceBrowserChrome,
    'edge': l10n.examMonitorDeviceBrowserEdge,
    'firefox': l10n.examMonitorDeviceBrowserFirefox,
    'safari': l10n.examMonitorDeviceBrowserSafari,
    'opera': l10n.examMonitorDeviceBrowserOpera,
    'samsung': l10n.examMonitorDeviceBrowserSamsung,
  };
  return switch (client) {
    'ios' => l10n.examMonitorDeviceIosApp,
    'android' => l10n.examMonitorDeviceAndroidApp,
    'web' => [l10n.examMonitorDeviceWeb, ?osNames[os], ?browserNames[browser]].join(' · '),
    _ => switch (os) {
      'macos' => l10n.examMonitorDeviceMacosApp,
      'windows' => l10n.examMonitorDeviceWindowsApp,
      _ => l10n.examMonitorDeviceUnknown,
    },
  };
}
