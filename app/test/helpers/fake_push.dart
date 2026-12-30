import 'dart:async';

import 'package:unicou_app/core/push/push_messaging.dart';

/// Push channel driven by the test: hand out [token], push taps / foreground messages / refreshes.
class FakePushMessaging implements PushMessaging {
  FakePushMessaging({this.token = 'fcm-token-aaaaaaaaaaaaaaaaaaaa', this.available = true, this.initial});

  String? token;
  bool available;
  PushMessage? initial;
  int permissionRequests = 0;
  int deletedTokens = 0;

  /// Not asked about yet: [requestPermission] answers [permitted] and settles it.
  bool undetermined = false;

  /// What the system settings say about notifications for the app.
  bool permitted = true;

  // ignore: close_sinks — lives as long as the test.
  final refresh = StreamController<String>.broadcast();
  // ignore: close_sinks
  final opened = StreamController<PushMessage>.broadcast();
  // ignore: close_sinks
  final foreground = StreamController<PushMessage>.broadcast();

  @override
  bool promptsOnSignIn = true;
  @override
  Future<PushPermission> permissionState() async =>
      undetermined ? PushPermission.undetermined : (permitted ? PushPermission.granted : PushPermission.denied);
  @override
  Future<bool> init() async => available;
  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    undetermined = false;
    return permitted;
  }

  @override
  Future<bool> permissionGranted() async => permitted && !undetermined;

  @override
  Future<String?> getToken() async => token;
  @override
  Stream<String> get onTokenRefresh => refresh.stream;
  @override
  Future<PushMessage?> getInitialMessage() async {
    final m = initial;
    initial = null;
    return m;
  }

  @override
  Stream<PushMessage> get onMessageOpenedApp => opened.stream;
  @override
  Stream<PushMessage> get onForegroundMessage => foreground.stream;
  @override
  Future<void> deleteToken() async {
    deletedTokens++;
    token = 'fcm-token-bbbbbbbbbbbbbbbbbbbb';
  }

  @override
  String get platform => 'ios';
}

PushMessage announcementPush({String cid = 'c1', String nid = 'n1', String? route}) => PushMessage(
  data: {'v': '1', 'type': 'announcement', 'course_id': cid, 'announcement_id': nid, 'route': route ?? '/courses/$cid/announcements'},
  title: '微積分',
  body: '新公告：期中考延期',
);
