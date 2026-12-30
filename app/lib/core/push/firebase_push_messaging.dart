import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../config/env.dart';
import '../firebase/native_firebase.dart';
import '../platform/capabilities.dart';
import 'push_messaging.dart';
import 'web_push_support.dart';

/// FCM through firebase_messaging (C-FBK-01). iOS / Android read their options from the native config files
/// (`google-services.json`, `GoogleService-Info.plist`); without them `Firebase.initializeApp` throws and [init]
/// reports push as unavailable — the app runs normally.
///
/// The Web App (a browser or an installed PWA) uses FCM web with the public config in the build's dart-defines
/// (`FCM_WEB_*`, see docs/runbook-push.md §8); without them push is simply off there. The Firebase JS SDK is
/// self-hosted (web/firebase/) and loaded only once push is turned on, never on a plain page load; the service
/// worker that shows a notification is the app's own (web/sw.js).
class FirebasePushMessaging implements PushMessaging {
  FirebasePushMessaging({PlatformCapabilities? capabilities}) : _caps = capabilities ?? PlatformCapabilities.current();

  final PlatformCapabilities _caps;
  FirebaseMessaging? _fm;
  Future<FirebaseMessaging?>? _starting;

  // ignore: close_sinks — lives as long as the app.
  final _foreground = StreamController<PushMessage>.broadcast();

  static PushMessage _of(RemoteMessage m) =>
      PushMessage(data: {for (final e in m.data.entries) e.key: '${e.value}'}, title: m.notification?.title, body: m.notification?.body);

  /// The Firebase app, set up on first use (on the web: the SDK is loaded then). null = unavailable.
  Future<FirebaseMessaging?> _messaging() => _starting ??= _start();

  Future<FirebaseMessaging?> _start() async {
    try {
      if (_caps.webPush) {
        await loadFirebaseWebSdk();
        if (Firebase.apps.isEmpty) {
          await Firebase.initializeApp(
            options: const FirebaseOptions(
              apiKey: Env.fcmWebApiKey,
              appId: Env.fcmWebAppId,
              messagingSenderId: Env.fcmWebSenderId,
              projectId: Env.fcmProjectId,
            ),
          );
        }
        final m = FirebaseMessaging.instance;
        // A push that arrives while the page is open: the browser shows nothing then, the app does.
        FirebaseMessaging.onMessage.listen((e) => _foreground.add(_of(e)));
        return _fm = m;
      }
      await nativeFirebaseApp();
      return _fm = FirebaseMessaging.instance;
    } on Object catch (e) {
      _starting = null;
      debugPrint('push disabled: Firebase is not configured ($e)');
      return null;
    }
  }

  @override
  bool get promptsOnSignIn => _caps.pushPromptOnSignIn;

  @override
  Future<bool> init() async {
    // The web: only checks what the browser and the build offer; the SDK waits until push is turned on.
    if (_caps.webPush) return Env.webPushConfigured && webPushCapable();
    return await _messaging() != null;
  }

  @override
  Future<bool> requestPermission() async {
    try {
      if (_caps.webPush) {
        if (await webRequestNotificationPermission() != 'granted') return false;
        return await _messaging() != null;
      }
      final m = await _messaging();
      return m != null && _granted(await m.requestPermission());
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> permissionGranted() async => await permissionState() == PushPermission.granted;

  @override
  Future<PushPermission> permissionState() async {
    try {
      if (_caps.webPush) {
        return switch (webNotificationPermission()) {
          'granted' => PushPermission.granted,
          'denied' => PushPermission.denied,
          _ => PushPermission.undetermined,
        };
      }
      final m = await _messaging();
      if (m == null) return PushPermission.denied;
      return switch ((await m.getNotificationSettings()).authorizationStatus) {
        AuthorizationStatus.authorized || AuthorizationStatus.provisional => PushPermission.granted,
        AuthorizationStatus.notDetermined => PushPermission.undetermined,
        _ => PushPermission.denied,
      };
    } on Object {
      return PushPermission.denied;
    }
  }

  static bool _granted(NotificationSettings s) =>
      s.authorizationStatus == AuthorizationStatus.authorized || s.authorizationStatus == AuthorizationStatus.provisional;

  @override
  Future<String?> getToken() async {
    try {
      final m = await _messaging();
      if (m == null) return null;
      if (_caps.webPush) {
        // The app's own service worker (scope = the base href) holds the subscription; FCM would otherwise register
        // a second one from /firebase-messaging-sw.js.
        // ignore: deprecated_member_use
        return await m.getToken(vapidKey: Env.fcmWebVapidKey, serviceWorkerScriptPath: webServiceWorkerScript());
      }
      // iOS hands out an FCM token only after APNs has given the device its token, which arrives a moment after
      // permission is granted; asking earlier throws (`apns-token-not-set`). Wait briefly for it.
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        for (var i = 0; i < 5 && await m.getAPNSToken() == null; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
      // The backend sends through FCM HTTP v1 to registration tokens (SDD §14.2), not to FIDs.
      // ignore: deprecated_member_use
      return await m.getToken();
    } on Object catch (e) {
      // iOS without an APNs token yet (simulator, missing entitlement) throws here.
      debugPrint('push token unavailable ($e)');
      return null;
    }
  }

  @override
  // ignore: deprecated_member_use
  Stream<String> get onTokenRefresh => _caps.webPush ? const Stream.empty() : _lateStream((m) => m.onTokenRefresh);

  @override
  Future<PushMessage?> getInitialMessage() async {
    if (_caps.webPush) return null; // a tapped notification opens the page at its route (web/sw.js)
    try {
      final m = await (await _messaging())?.getInitialMessage();
      return m == null ? null : _of(m);
    } on Object {
      return null;
    }
  }

  @override
  Stream<PushMessage> get onMessageOpenedApp => _caps.webPush
      ? webNotificationClicks().map((route) => PushMessage(data: {'route': route}))
      : FirebaseMessaging.onMessageOpenedApp.map(_of);

  @override
  Stream<PushMessage> get onForegroundMessage => _caps.webPush ? _foreground.stream : FirebaseMessaging.onMessage.map(_of);

  /// A stream of the Firebase instance that is set up by the time someone listens (iOS / Android: already, after [init]).
  Stream<T> _lateStream<T>(Stream<T> Function(FirebaseMessaging m) of) => of(_fm ?? FirebaseMessaging.instance);

  @override
  Future<void> deleteToken() async {
    try {
      // On the web only a browser that has allowed notifications has a token to drop.
      final m = _caps.webPush ? (webNotificationPermission() == 'granted' ? await _messaging() : null) : await _messaging();
      // ignore: deprecated_member_use
      await m?.deleteToken();
    } on Object {
      // Best effort.
    }
  }

  @override
  String get platform => _caps.clientName;
}
