// Android shows a notification's small icon as a white silhouette of its alpha channel. The launcher icon is an
// opaque square, so without a monochrome icon pushes and class reminders show a blank white blob in the status bar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/notifications/android_channels.dart';

void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  final icon = File('android/app/src/main/res/drawable/$androidNotificationIcon.xml');

  test('the small icon is a white vector drawable', () {
    expect(icon.existsSync(), isTrue, reason: icon.path);
    final xml = icon.readAsStringSync();
    expect(xml, contains('<vector'));
    final fills = RegExp(r'android:fillColor="([^"]+)"').allMatches(xml).map((m) => m[1]).toSet();
    expect(fills, {'#FFFFFFFF'});
  });

  test('FCM uses it, and the brand colour, for pushes shown by the system', () {
    expect(manifest, contains('android:name="com.google.firebase.messaging.default_notification_icon"'));
    expect(manifest, contains('android:resource="@drawable/$androidNotificationIcon"'));
    expect(manifest, contains('android:name="com.google.firebase.messaging.default_notification_color"'));
    expect(manifest, contains('android:resource="@color/notification_color"'));
    expect(File('android/app/src/main/res/values/colors.xml').readAsStringSync(), contains('name="notification_color"'));
  });

  test('class reminders use it too, not the launcher icon', () {
    final src = File('lib/core/notifications/plugin_local_notifier.dart').readAsStringSync();
    expect(src, isNot(contains('@mipmap/ic_launcher')));
    expect(src, contains("AndroidInitializationSettings('@drawable/\$androidNotificationIcon')"));
  });
}
