/// Not a browser: nothing here is used.
bool webPushCapable() => false;

String webNotificationPermission() => 'denied';

Future<String> webRequestNotificationPermission() async => 'denied';

Future<void> loadFirebaseWebSdk() async {}

String webServiceWorkerScript() => 'sw.js';

/// A tapped notification's route, posted by the service worker to the page that is already open.
Stream<String> webNotificationClicks() => const Stream.empty();
