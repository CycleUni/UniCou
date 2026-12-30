import 'dart:async';
import 'dart:io';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/analytics/analytics_native.dart';

void main() {
  test('calls wait for Firebase, then go out in order after collection is turned on', () async {
    final fa = _FakeFirebase();
    final started = Completer<FirebaseAnalytics>();
    final analytics = FirebaseAppAnalytics(start: () => started.future)
      ..setUser(signedIn: true, role: 'teacher')
      ..pageView('/courses/0190f0f0-0000-7000-8000-000000000001/live?key=secret#token=abc')
      ..event('login', {'method': 'google', 'count': 2, 'flag': true, 'none': null});
    await pumpEventQueue();
    expect(fa.calls, isEmpty);

    started.complete(fa);
    await pumpEventQueue();
    analytics.setUser(signedIn: false);
    await pumpEventQueue();
    expect(fa.calls, [
      'collect true',
      'role teacher',
      'screen /courses/:id/live',
      'login {method: google, count: 2, flag: true}',
      'role null',
    ]);
  });

  test('without Firebase configuration nothing is sent and nothing throws', () async {
    FirebaseAppAnalytics(start: () async => throw StateError('no config'))
      ..pageView('/home')
      ..event('login');
    await pumpEventQueue();
  });

  test('a call Firebase refuses does not stop the next one', () async {
    final fa = _FakeFirebase()..refuse = 'login';
    FirebaseAppAnalytics(start: () async => fa)
      ..event('login')
      ..event('sign_up');
    await pumpEventQueue();
    expect(fa.calls, ['collect true', 'sign_up {}']);
  });

  // The plugin registers itself on the web too; turning web push on must not fetch Firebase Analytics.
  test('web push leaves Firebase Analytics out', () {
    final js = File('lib/core/push/web_push_support_web.dart').readAsStringSync();
    expect(js, matches(RegExp(r"flutterfire_ignore_scripts'\] = \[[^\]]*'analytics'")));
  });

  // Off until the app turns collection on, and never an advertising id: the native SDK starts before any Dart runs.
  test('the native projects keep collection, ad ids and automatic screen names off', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    for (final key in [
      'firebase_analytics_collection_enabled',
      'google_analytics_adid_collection_enabled',
      'google_analytics_default_allow_ad_storage',
      'google_analytics_default_allow_ad_user_data',
      'google_analytics_default_allow_ad_personalization_signals',
      'google_analytics_automatic_screen_reporting_enabled',
    ]) {
      expect(manifest, matches(RegExp('android:name="$key"\\s+android:value="false"')), reason: key);
    }
    for (final permission in [
      'com.google.android.gms.permission.AD_ID',
      'android.permission.ACCESS_ADSERVICES_AD_ID',
      'android.permission.ACCESS_ADSERVICES_ATTRIBUTION',
    ]) {
      expect(manifest, contains('android:name="$permission" tools:node="remove"'));
    }

    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    for (final key in [
      'FIREBASE_ANALYTICS_COLLECTION_ENABLED',
      'GOOGLE_ANALYTICS_IDFV_COLLECTION_ENABLED',
      'GOOGLE_ANALYTICS_DEFAULT_ALLOW_AD_STORAGE',
      'GOOGLE_ANALYTICS_DEFAULT_ALLOW_AD_USER_DATA',
      'GOOGLE_ANALYTICS_DEFAULT_ALLOW_AD_PERSONALIZATION_SIGNALS',
      'GOOGLE_ANALYTICS_REGISTRATION_WITH_AD_NETWORK_ENABLED',
      'FirebaseAutomaticScreenReportingEnabled',
    ]) {
      expect(plist, matches(RegExp('<key>$key</key>\\s*<false/>')), reason: key);
    }
    for (final build in ['tool/build_native.sh', '../.github/workflows/release-native.yml']) {
      expect(File(build).readAsStringSync(), contains('FIREBASE_ANALYTICS_WITHOUT_ADID'), reason: build);
    }
  });
}

class _FakeFirebase extends Fake implements FirebaseAnalytics {
  final calls = <String>[];
  String? refuse;

  @override
  Future<void> setAnalyticsCollectionEnabled(bool enabled) async => calls.add('collect $enabled');

  @override
  Future<void> setUserProperty({required String name, required String? value, AnalyticsCallOptions? callOptions}) async =>
      calls.add('$name $value');

  @override
  Future<void> logScreenView({
    String? screenClass,
    String? screenName,
    Map<String, Object>? parameters,
    AnalyticsCallOptions? callOptions,
  }) async => calls.add('screen $screenName');

  @override
  Future<void> logEvent({
    required String name,
    Map<String, Object>? parameters,
    List<AnalyticsEventItem>? items,
    AnalyticsCallOptions? callOptions,
  }) async {
    if (name == refuse) throw ArgumentError(name);
    calls.add('$name $parameters');
  }
}
