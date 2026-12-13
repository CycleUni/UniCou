import 'dart:async';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'local_notifier.dart';

/// Tint of the small icon, as `notification_color` in res/values/colors.xml.
const _brandBlue = Color(0xFF264A7A);

/// Asia/Taipei: course meeting times are wall-clock times there (SDD §22.10), whatever zone the phone is in.
const reminderTimeZone = 'Asia/Taipei';

/// The next instant at [minuteOfDay] on [weekday] (0 = Sunday) in [location], strictly after [now].
tz.TZDateTime nextWeekly(tz.TZDateTime now, int weekday, int minuteOfDay) {
  var t = tz.TZDateTime(now.location, now.year, now.month, now.day, minuteOfDay ~/ 60, minuteOfDay % 60);
  final shift = (weekday - (t.weekday % 7) + 7) % 7;
  t = t.add(Duration(days: shift));
  if (!t.isAfter(now)) t = t.add(const Duration(days: 7));
  return t;
}

/// flutter_local_notifications on iOS / Android (C-FBK-02). Weekly repeats are matched on weekday + time
/// (`DateTimeComponents.dayOfWeekAndTime`), so a reminder keeps firing without the app being opened. Android uses
/// inexact alarms (no exact-alarm permission): the OS may deliver a few minutes late in battery saving.
class PluginLocalNotifier implements LocalNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  final _taps = StreamController<String>.broadcast();
  Future<bool>? _ready;

  @override
  bool get supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  @override
  Future<void> init() async {
    await _init();
  }

  Future<bool> _init() => _ready ??= () async {
    if (!supported) return false;
    try {
      tzdata.initializeTimeZones();
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/$androidNotificationIcon'),
          // Permission is asked when the user turns reminders on, not at launch.
          iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
        ),
        onDidReceiveNotificationResponse: (r) {
          final p = r.payload;
          if (p != null && p.isNotEmpty) _taps.add(p);
        },
      );
      return true;
    } on Object catch (e) {
      debugPrint('local notifications unavailable ($e)');
      return false;
    }
  }();

  @override
  Future<bool> requestPermission() async {
    if (!await _init()) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        return await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(
              alert: true,
              sound: true,
            ) ??
            false;
      }
      return await _plugin
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission() ??
          true;
    } on Object {
      return false;
    }
  }

  @override
  Future<bool?> notificationsEnabled() async {
    if (!await _init()) return null;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final p = await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.checkPermissions();
        return p?.isEnabled;
      }
      return await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.areNotificationsEnabled();
    } on Object {
      return null;
    }
  }

  @override
  Future<bool> openNotificationSettings() async {
    if (!await _init()) return false;
    try {
      return await _plugin.openAppNotificationSettings() ?? false;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> ensureChannels(List<NotificationChannelSpec> channels) async {
    if (defaultTargetPlatform != TargetPlatform.android || !await _init()) return;
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    for (final c in channels) {
      try {
        // Creating an existing channel only updates its name and description; the user's choices stay.
        await android?.createNotificationChannel(
          AndroidNotificationChannel(c.id, c.name, description: c.description, importance: Importance.high),
        );
      } on Object catch (e) {
        debugPrint('notification channel ${c.id} not created ($e)');
      }
    }
  }

  @override
  Future<List<int>> pendingIds() async {
    if (!await _init()) return const [];
    try {
      return [for (final p in await _plugin.pendingNotificationRequests()) p.id];
    } on Object {
      return const [];
    }
  }

  @override
  Future<void> cancel(int id) async {
    if (!await _init()) return;
    await _plugin.cancel(id: id);
  }

  @override
  Future<void> scheduleWeekly(WeeklyNotification n, {required String channelName, required String channelDescription}) async {
    if (!await _init()) return;
    final at = nextWeekly(tz.TZDateTime.now(tz.getLocation(reminderTimeZone)), n.weekday, n.minuteOfDay);
    await _plugin.zonedSchedule(
      id: n.id,
      scheduledDate: at,
      title: n.title,
      body: n.body,
      payload: n.route,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          classReminderChannelId,
          channelName,
          channelDescription: channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          color: _brandBlue,
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );
  }

  @override
  Stream<String> get onTap => _taps.stream;

  @override
  Future<String?> launchRoute() async {
    if (!await _init()) return null;
    try {
      final d = await _plugin.getNotificationAppLaunchDetails();
      if (d == null || !d.didNotificationLaunchApp) return null;
      return d.notificationResponse?.payload;
    } on Object {
      return null;
    }
  }
}
