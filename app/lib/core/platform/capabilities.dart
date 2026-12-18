import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the running client can do, in one place, instead of `kIsWeb` / `defaultTargetPlatform` checks scattered over
/// the code. Each getter names a capability (what the code wants to know), not a platform (how it finds out), so a
/// new target changes this file only. Tests build one with [PlatformCapabilities.new] or override
/// [platformCapabilitiesProvider]; code outside the widget tree (top-level helpers) uses [PlatformCapabilities.current].
@immutable
class PlatformCapabilities {
  const PlatformCapabilities({required this.isWeb, this.platform = TargetPlatform.android});

  /// The platform this process runs on.
  factory PlatformCapabilities.current() => PlatformCapabilities(isWeb: kIsWeb, platform: defaultTargetPlatform);

  final bool isWeb;
  final TargetPlatform platform;

  bool get isIos => !isWeb && platform == TargetPlatform.iOS;
  bool get isAndroid => !isWeb && platform == TargetPlatform.android;

  /// A phone or tablet app (iOS / Android), not a browser and not a desktop shell.
  bool get isMobileApp => isIos || isAndroid;

  /// `web` / `ios` / `android`: the client name the API and the live socket know. Desktop shells count as `android`
  /// there, as before.
  String get clientName => isWeb ? 'web' : (platform == TargetPlatform.iOS ? 'ios' : 'android');

  /// `web` / `ios` / `android` / `macos` / `windows` / `linux` / `other`: for the `X-UniCou-App` header.
  String get appPlatformName {
    if (isWeb) return 'web';
    return switch (platform) {
      TargetPlatform.iOS => 'ios',
      TargetPlatform.android => 'android',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.windows => 'windows',
      TargetPlatform.linux => 'linux',
      TargetPlatform.fuchsia => 'other',
    };
  }

  /// Push through the browser (service worker + Web Push) rather than the OS.
  bool get webPush => isWeb;

  /// The OS delivers push (FCM / APNs token).
  bool get nativePush => !isWeb;

  /// The app asks for notification permission right after sign-in (the browser wants a user gesture instead).
  bool get pushPromptOnSignIn => !isWeb;

  /// Notifications the app schedules itself (class reminders).
  bool get localNotifications => isMobileApp;

  /// A position can be read (the browser asks for it itself; geolocator on the phones).
  bool get gps => true;

  /// The OS has a settings page to send the user to when location is denied for good.
  bool get gpsSettingsLink => !isWeb;

  /// A camera to scan a QR code or take a photo with (not on the web or on desktop).
  bool get cameraScan => isMobileApp;

  /// Files are written by the browser's download, rather than saved by the app into a folder or shared.
  bool get fileSaveViaBrowser => isWeb;

  /// The page can read SEB's request headers / exam browser state from the browser (`seb_headers_web`).
  bool get sebHeaders => isWeb;

  /// A background tab keeps its socket; native apps drop it after [liveBackgroundGrace] in the background.
  bool get keepsSocketInBackground => isWeb;

  /// Tokens live in secure storage (native) rather than cookies the browser manages.
  bool get nativeTokenStorage => !isWeb;

  /// Sign in with Apple / Google run inline from our own button instead of the provider's web button.
  bool get inlineIdProviderButtons => !isWeb;
}

final platformCapabilitiesProvider = Provider<PlatformCapabilities>((ref) => PlatformCapabilities.current());
