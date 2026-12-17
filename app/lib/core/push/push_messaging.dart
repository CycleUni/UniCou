import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A received push (FCM data payload, all strings; SDD §14.2):
/// `{v: "1", type: announcement|activity, course_id, <type>_id, route}`. Attendance never pushes (D-18);
/// any other `type` is tolerated (only the route is used).
class PushMessage {
  const PushMessage({this.data = const {}, this.title, this.body});

  final Map<String, String> data;
  final String? title;
  final String? body;

  String? get type => data['type'];
  String? get courseId => data['course_id'];
  String? get route => data['route'];
}

/// What the OS says about showing notifications.
enum PushPermission { granted, denied, undetermined }

/// The platform push channel (FCM on iOS / Android, and FCM web in a browser or an installed PWA). Behind an
/// interface so tests use a fake and a build without push uses [NoPushMessaging].
abstract class PushMessaging {
  /// Asks for permission on its own after sign-in. false on the web: a browser asks only in answer to a click
  /// (Safari and Firefox refuse otherwise, Chrome mutes the page), so [PushService.enableWeb] does it from a button.
  bool get promptsOnSignIn;

  /// Whether notifications may be shown, were refused, or have not been asked about yet.
  Future<PushPermission> permissionState();

  /// Sets the channel up. false = push unavailable (web, Firebase not configured, init failed); the rest
  /// of the interface is then never used.
  Future<bool> init();

  /// Asks the OS for permission to show notifications (iOS, Android 13+). true when granted.
  Future<bool> requestPermission();

  /// Whether notifications may be shown now, without asking (the user may have changed it in the system settings).
  Future<bool> permissionGranted();

  /// The FCM registration token, or null when there is none (yet).
  Future<String?> getToken();

  /// FCM rotated the token.
  Stream<String> get onTokenRefresh;

  /// The notification that cold-started the app, if any (read once).
  Future<PushMessage?> getInitialMessage();

  /// A notification tapped while the app was in the background.
  Stream<PushMessage> get onMessageOpenedApp;

  /// A message received while the app is in the foreground (the OS shows nothing then).
  Stream<PushMessage> get onForegroundMessage;

  /// Drops the device's token locally (sign-out), so the next user gets a fresh one.
  Future<void> deleteToken();

  /// `ios` / `android` for `PUT /me/push-tokens/{token}`.
  String get platform;
}

/// Push disabled: web, tests, or a build without Firebase configuration.
class NoPushMessaging implements PushMessaging {
  const NoPushMessaging();

  @override
  bool get promptsOnSignIn => true;
  @override
  Future<PushPermission> permissionState() async => PushPermission.denied;
  @override
  Future<bool> init() async => false;
  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<bool> permissionGranted() async => false;
  @override
  Future<String?> getToken() async => null;
  @override
  Stream<String> get onTokenRefresh => const Stream.empty();
  @override
  Future<PushMessage?> getInitialMessage() async => null;
  @override
  Stream<PushMessage> get onMessageOpenedApp => const Stream.empty();
  @override
  Stream<PushMessage> get onForegroundMessage => const Stream.empty();
  @override
  Future<void> deleteToken() async {}
  @override
  String get platform => 'android';
}

/// Overridden in main() with the Firebase channel on iOS / Android.
final pushMessagingProvider = Provider<PushMessaging>((ref) => const NoPushMessaging());
