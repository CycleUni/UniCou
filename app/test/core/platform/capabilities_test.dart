import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/config/app_version.dart';
import 'package:unicou_app/core/platform/capabilities.dart';

void main() {
  PlatformCapabilities caps(TargetPlatform p, {bool web = false}) => PlatformCapabilities(isWeb: web, platform: p);

  test('web: browser push, no camera scan, no OS settings link, keeps its socket in a background tab', () {
    final c = caps(TargetPlatform.android, web: true);
    expect(c.clientName, 'web');
    expect(c.webPush, isTrue);
    expect(c.nativePush, isFalse);
    expect(c.pushPromptOnSignIn, isFalse);
    expect(c.cameraScan, isFalse);
    expect(c.gpsSettingsLink, isFalse);
    expect(c.gps, isTrue);
    expect(c.sebHeaders, isTrue);
    expect(c.fileSaveViaBrowser, isTrue);
    expect(c.keepsSocketInBackground, isTrue);
    expect(c.localNotifications, isFalse);
    expect(c.isIos, isFalse, reason: 'a browser on an iPhone is still the web client');
  });

  for (final p in [TargetPlatform.iOS, TargetPlatform.android]) {
    test('$p app: OS push and prompt, camera, local notifications, drops the socket in the background', () {
      final c = caps(p);
      expect(c.clientName, p == TargetPlatform.iOS ? 'ios' : 'android');
      expect(c.isMobileApp, isTrue);
      expect(c.nativePush && c.pushPromptOnSignIn && c.cameraScan && c.localNotifications && c.gpsSettingsLink, isTrue);
      expect(c.webPush || c.sebHeaders || c.keepsSocketInBackground, isFalse);
    });
  }

  test('desktop shell: no camera, no local notifications; names itself for the app header, `android` for the socket', () {
    final c = caps(TargetPlatform.macOS);
    expect(c.cameraScan, isFalse);
    expect(c.localNotifications, isFalse);
    expect(c.appPlatformName, 'macos');
    expect(c.clientName, 'android');
  });

  test('appPlatformName keeps its parameters', () {
    expect(appPlatformName(isWeb: true), 'web');
    expect(appPlatformName(isWeb: false, platform: TargetPlatform.iOS), 'ios');
    expect(appPlatformName(isWeb: false, platform: TargetPlatform.linux), 'linux');
  });
}
