import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';

import '../firebase/native_firebase.dart';
import 'analytics.dart';

/// Google Analytics 4 in the iOS / Android app, through Firebase Analytics (the Web App uses gtag.js instead). It
/// reports to the GA4 property the Firebase project is linked to, not to GA_MEASUREMENT_ID, which here only says
/// whether analytics is on ([nativeAnalytics]).
///
/// Collection is off in Info.plist and AndroidManifest.xml until this class turns it on, so nothing is sent by a build
/// without analytics. There too: no advertising ids, no ad signals, and no automatic screen names.
class FirebaseAppAnalytics implements Analytics {
  /// [start] gives the Firebase instance; it is called once. A failure means no analytics, never an error.
  FirebaseAppAnalytics({Future<FirebaseAnalytics> Function() start = _firebase}) {
    _last = () async {
      try {
        final fa = await start();
        await fa.setAnalyticsCollectionEnabled(true);
        _fa = fa;
      } on Object catch (e) {
        debugPrint('analytics disabled: Firebase is not configured ($e)');
      }
    }();
  }

  FirebaseAnalytics? _fa;

  /// The end of the queue: calls wait for Firebase to start and then go out in order.
  late Future<void> _last;

  static Future<FirebaseAnalytics> _firebase() async => FirebaseAnalytics.instanceFor(app: await nativeFirebaseApp());

  void _send(Future<void> Function(FirebaseAnalytics fa) call) {
    _last = _last.then((_) async {
      final fa = _fa;
      if (fa == null) return;
      try {
        await call(fa);
      } on Object catch (e) {
        // Analytics never breaks the app.
        debugPrint('analytics: $e');
      }
    });
  }

  @override
  void pageView(String path) => _send((fa) => fa.logScreenView(screenName: redactPath(path)));

  @override
  void event(String name, [Map<String, Object?> params = const {}]) => _send(
    (fa) => fa.logEvent(
      name: name,
      // Firebase takes text and numbers only.
      parameters: {
        for (final MapEntry(:key, :value) in params.entries)
          if (value != null) key: value is num ? value : '$value',
      },
    ),
  );

  @override
  void setUser({required bool signedIn, String? role}) => _send((fa) => fa.setUserProperty(name: 'role', value: signedIn ? role : null));
}

/// The app's analytics: on in a production build with a GA_MEASUREMENT_ID. Otherwise collection is turned off, since
/// Firebase remembers it from an earlier build on the same phone.
Analytics nativeAnalytics({required bool enabled}) {
  if (enabled) return FirebaseAppAnalytics();
  unawaited(_turnOff());
  return const NoAnalytics();
}

Future<void> _turnOff() async {
  try {
    await (await FirebaseAppAnalytics._firebase()).setAnalyticsCollectionEnabled(false);
  } on Object {
    // No Firebase configuration: nothing collects.
  }
}
