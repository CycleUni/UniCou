import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// The browser can show a push: Notifications, Service Workers and Push exist, on https (or localhost). An iPhone
/// Safari tab has no Notification API until the site is added to the Home Screen, so it is false there.
bool webPushCapable() {
  if (!web.window.isSecureContext) return false;
  return globalContext.has('Notification') && globalContext.has('PushManager') && web.window.navigator.has('serviceWorker');
}

/// `granted`, `denied` or `default`.
String webNotificationPermission() => web.Notification.permission;

/// Must be called from a click handler.
Future<String> webRequestNotificationPermission() async => (await web.Notification.requestPermission().toDart).toDart;

/// The service worker (app/web/sw.js, scope = the base href) that shows the notification: given to FCM so it does
/// not register a second one of its own.
String webServiceWorkerScript() => Uri.parse(web.document.baseURI).resolve('sw.js').toString();

Future<void>? _sdk;

/// Loads the self-hosted Firebase SDK (web/firebase/) and hands it to firebase_core_web, which would otherwise
/// fetch it from gstatic (blocked by the CSP, SDD §7.1). Only when push is turned on, never on a plain page load.
Future<void> loadFirebaseWebSdk() => _sdk ??= () async {
  final base = Uri.parse(web.document.baseURI);
  Future<JSAny> load(String file) => importModule(base.resolve('firebase/$file').toString().toJS).toDart;
  final app = await load('firebase-app.js');
  final messaging = await load('firebase-messaging.js');
  globalContext['firebase_core'] = app;
  globalContext['firebase_messaging'] = messaging;
  // Everything else firebase_core_web would inject stays out, Firebase Analytics too: the plugin registers itself on the
  // web, where the app uses gtag.js instead (web/analytics.js).
  globalContext['flutterfire_ignore_scripts'] = ['core', 'messaging', 'app', 'analytics'].map((e) => e.toJS).toList().toJS;
}();

/// Taps on a notification while the app is open: the service worker focuses the page and posts the route.
Stream<String> webNotificationClicks() {
  // ignore: close_sinks — lives as long as the page.
  final controller = StreamController<String>.broadcast();
  web.window.navigator.serviceWorker.addEventListener(
    'message',
    ((web.MessageEvent e) {
      final d = e.data;
      if (d == null || !d.isA<JSObject>()) return;
      final o = d as JSObject;
      if ((o['type'] as JSString?)?.toDart != 'push-open') return;
      final route = (o['route'] as JSString?)?.toDart;
      if (route != null) controller.add(route);
    }).toJS,
  );
  return controller.stream;
}
