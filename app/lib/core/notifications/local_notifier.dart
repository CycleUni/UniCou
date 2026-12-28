import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'android_channels.dart';

export 'android_channels.dart';

/// One weekly local notification: every [weekday] (backend numbering, 0 = Sunday) at [minuteOfDay] on the clock of [timeZone]
/// (that of the class, SDD §22.103). [route] is opened when it is tapped.
class WeeklyNotification {
  const WeeklyNotification({
    required this.id,
    required this.weekday,
    required this.minuteOfDay,
    this.timeZone = 'Asia/Taipei',
    required this.title,
    required this.body,
    required this.route,
  });

  final int id;
  final int weekday;
  final int minuteOfDay;

  /// IANA name, or `UTC`.
  final String timeZone;
  final String title;
  final String body;
  final String route;

  @override
  bool operator ==(Object other) =>
      other is WeeklyNotification &&
      other.id == id &&
      other.weekday == weekday &&
      other.minuteOfDay == minuteOfDay &&
      other.timeZone == timeZone &&
      other.title == title &&
      other.body == body &&
      other.route == route;

  @override
  int get hashCode => Object.hash(id, weekday, minuteOfDay, timeZone, title, body, route);

  @override
  String toString() => 'WeeklyNotification($id, $weekday, $minuteOfDay, $timeZone, $title, $body, $route)';
}

/// Notifications scheduled on the device itself (C-FBK-02, class reminders): no server, no push. iOS / Android only;
/// the web build (and tests) use [NoLocalNotifier]. Behind an interface so tests use a fake.
abstract class LocalNotifier {
  /// false on the web, or when the platform plugin failed to start: reminders are then not offered.
  bool get supported;

  /// Sets the plugin up (time zones, tap handling). Safe to call more than once.
  Future<void> init();

  /// Asks the OS for permission to show notifications (iOS, Android 13+). true when allowed.
  Future<bool> requestPermission();

  /// Whether the OS currently lets the app show notifications: false once the user turned them off in the system
  /// settings (after allowing them at first), null when it cannot tell.
  Future<bool?> notificationsEnabled();

  /// Opens this app's notification page in the system settings (iOS / Android). false when it could not.
  Future<bool> openNotificationSettings();

  /// Creates (or renames) the Android notification channels; a no-op elsewhere.
  Future<void> ensureChannels(List<NotificationChannelSpec> channels);

  /// Ids of notifications scheduled by this app that have not fired yet.
  Future<List<int>> pendingIds();

  Future<void> cancel(int id);

  /// Schedules [n] to repeat every week; [channelName] / [channelDescription] name the Android channel.
  Future<void> scheduleWeekly(WeeklyNotification n, {required String channelName, required String channelDescription});

  /// Routes of tapped notifications while the app runs.
  Stream<String> get onTap;

  /// The route of the notification that launched the app, if any (read once).
  Future<String?> launchRoute();
}

class NoLocalNotifier implements LocalNotifier {
  const NoLocalNotifier();

  @override
  bool get supported => false;
  @override
  Future<void> init() async {}
  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<bool?> notificationsEnabled() async => null;
  @override
  Future<bool> openNotificationSettings() async => false;
  @override
  Future<void> ensureChannels(List<NotificationChannelSpec> channels) async {}
  @override
  Future<List<int>> pendingIds() async => const [];
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> scheduleWeekly(WeeklyNotification n, {required String channelName, required String channelDescription}) async {}
  @override
  Stream<String> get onTap => const Stream.empty();
  @override
  Future<String?> launchRoute() async => null;
}

/// Overridden in main() with the plugin on iOS / Android.
final localNotifierProvider = Provider<LocalNotifier>((ref) => const NoLocalNotifier());
