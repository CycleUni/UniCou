import 'dart:async';

import 'package:unicou_app/core/notifications/local_notifier.dart';

/// Local notifications held in memory: what is scheduled, permission answers, taps pushed by the test.
class FakeLocalNotifier implements LocalNotifier {
  FakeLocalNotifier({this.allow = true, this.launch, this.enabled = true});

  bool allow;
  String? launch;

  /// What [notificationsEnabled] answers (the system settings switch).
  bool? enabled;
  int permissionRequests = 0;
  int settingsOpened = 0;
  final scheduled = <int, WeeklyNotification>{};
  final channels = <String>{};

  /// The Android channels last created, by id.
  final created = <String, NotificationChannelSpec>{};

  // ignore: close_sinks — lives as long as the test.
  final taps = StreamController<String>.broadcast();

  @override
  bool get supported => true;
  @override
  Future<void> init() async {}
  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    if (allow) enabled = true;
    return allow;
  }

  @override
  Future<bool?> notificationsEnabled() async => enabled;
  @override
  Future<bool> openNotificationSettings() async {
    settingsOpened++;
    return true;
  }

  @override
  Future<void> ensureChannels(List<NotificationChannelSpec> channels) async {
    for (final c in channels) {
      created[c.id] = c;
    }
  }

  @override
  Future<List<int>> pendingIds() async => scheduled.keys.toList();
  @override
  Future<void> cancel(int id) async => scheduled.remove(id);
  @override
  Future<void> scheduleWeekly(WeeklyNotification n, {required String channelName, required String channelDescription}) async {
    scheduled[n.id] = n;
    channels.add(channelName);
  }

  @override
  Stream<String> get onTap => taps.stream;
  @override
  Future<String?> launchRoute() async {
    final r = launch;
    launch = null;
    return r;
  }

  List<WeeklyNotification> get sorted => scheduled.values.toList()..sort((a, b) => a.id.compareTo(b.id));
}
