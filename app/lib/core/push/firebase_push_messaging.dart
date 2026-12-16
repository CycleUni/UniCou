import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'push_messaging.dart';

/// FCM through firebase_messaging (C-FBK-01; iOS / Android only). Firebase reads its options from the
/// native config files (`google-services.json`, `GoogleService-Info.plist`); without them
/// `Firebase.initializeApp` throws and [init] reports push as unavailable — the app runs normally.
class FirebasePushMessaging implements PushMessaging {
  FirebaseMessaging? _fm;

  FirebaseMessaging get _m => _fm!;

  static PushMessage _of(RemoteMessage m) =>
      PushMessage(data: {for (final e in m.data.entries) e.key: '${e.value}'}, title: m.notification?.title, body: m.notification?.body);

  @override
  Future<bool> init() async {
    if (kIsWeb) return false;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      _fm = FirebaseMessaging.instance;
      return true;
    } on Object catch (e) {
      debugPrint('push disabled: Firebase is not configured ($e)');
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      return _granted(await _m.requestPermission());
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> permissionGranted() async {
    try {
      return _granted(await _m.getNotificationSettings());
    } on Object {
      return false;
    }
  }

  static bool _granted(NotificationSettings s) =>
      s.authorizationStatus == AuthorizationStatus.authorized || s.authorizationStatus == AuthorizationStatus.provisional;

  @override
  Future<String?> getToken() async {
    try {
      // iOS hands out an FCM token only after APNs has given the device its token, which arrives a moment after
      // permission is granted; asking earlier throws (`apns-token-not-set`). Wait briefly for it.
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        for (var i = 0; i < 5 && await _m.getAPNSToken() == null; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
      // The backend sends through FCM HTTP v1 to registration tokens (SDD §14.2), not to FIDs.
      // ignore: deprecated_member_use
      return await _m.getToken();
    } on Object catch (e) {
      // iOS without an APNs token yet (simulator, missing entitlement) throws here.
      debugPrint('push token unavailable ($e)');
      return null;
    }
  }

  @override
  // ignore: deprecated_member_use
  Stream<String> get onTokenRefresh => _m.onTokenRefresh;

  @override
  Future<PushMessage?> getInitialMessage() async {
    try {
      final m = await _m.getInitialMessage();
      return m == null ? null : _of(m);
    } on Object {
      return null;
    }
  }

  @override
  Stream<PushMessage> get onMessageOpenedApp => FirebaseMessaging.onMessageOpenedApp.map(_of);

  @override
  Stream<PushMessage> get onForegroundMessage => FirebaseMessaging.onMessage.map(_of);

  @override
  Future<void> deleteToken() async {
    try {
      // ignore: deprecated_member_use
      await _m.deleteToken();
    } on Object {
      // Best effort.
    }
  }

  @override
  String get platform => defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
}
