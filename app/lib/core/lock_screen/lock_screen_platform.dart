import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One open question on the lock screen: an iOS Live Activity (16.2+) or an Android Live Update (16+; an ongoing
/// notification on older Android). Display data only: never answers.
class LockScreenQuestion {
  const LockScreenQuestion({required this.activityId, required this.runNo, required this.courseTitle, required this.title, this.endsAt});

  final String activityId;
  final int runNo;
  final String courseTitle;
  final String title;

  /// When answering closes (epoch ms; null = no timer): the lock screen counts down to it.
  final int? endsAt;

  /// The same with [endsAt] moved from server time to the device's clock, which the lock screen counts down by.
  LockScreenQuestion onDevice(int offsetMs) => LockScreenQuestion(
    activityId: activityId,
    runNo: runNo,
    courseTitle: courseTitle,
    title: title,
    endsAt: switch (endsAt) {
      final e? => e - offsetMs,
      null => null,
    },
  );

  Map<String, Object?> toMap() => {
    'activity_id': activityId,
    'run_no': runNo,
    'course_title': courseTitle,
    'title': title,
    'ends_at': endsAt,
  };
}

/// The native side of the lock-screen "question open" pilot. Behind an interface so tests use a fake and the web
/// (and any platform without it) uses [NoLockScreen].
abstract class LockScreenPlatform {
  /// Whether this device can show it (iOS 16.2+ with Live Activities allowed; Android with notifications allowed).
  Future<bool> supported();

  /// Whether it is now shown (false: Live Activities or notifications are off).
  Future<bool> show(LockScreenQuestion q);

  Future<void> end(String activityId);

  /// Ends every one of ours except [keep]: leftovers of an earlier run of the app, or all of them on sign-out.
  Future<void> endAllExcept(Set<String> keep);

  /// iOS: the push token of a shown Live Activity, which the server ends it by when the question closes.
  Stream<({String activityId, String token})> get pushTokens;
}

class NoLockScreen implements LockScreenPlatform {
  const NoLockScreen();
  @override
  Future<bool> supported() async => false;
  @override
  Future<bool> show(LockScreenQuestion q) async => false;
  @override
  Future<void> end(String activityId) async {}
  @override
  Future<void> endAllExcept(Set<String> keep) async {}
  @override
  Stream<({String activityId, String token})> get pushTokens => const Stream.empty();
}

/// `com.cycleuni.unicou/question_live`: ios/Runner/QuestionLiveActivity.swift and
/// android/app/src/main/kotlin/com/cycleuni/unicou/QuestionLiveUpdate.kt.
class MethodChannelLockScreen implements LockScreenPlatform {
  MethodChannelLockScreen() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'pushToken') return;
      final args = call.arguments;
      if (args is! Map) return;
      final id = args['activity_id'];
      final token = args['token'];
      if (id is String && token is String) _tokens.add((activityId: id, token: token));
    });
  }

  static const _channel = MethodChannel('com.cycleuni.unicou/question_live');
  final _tokens = StreamController<({String activityId, String token})>.broadcast();

  @override
  Future<bool> supported() async {
    try {
      return await _channel.invokeMethod<bool>('supported') ?? false;
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> show(LockScreenQuestion q) async {
    try {
      return await _channel.invokeMethod<bool>('show', q.toMap()) ?? false;
    } on Object catch (e) {
      debugPrint('lock screen question not shown ($e)');
      return false;
    }
  }

  @override
  Future<void> end(String activityId) async {
    try {
      await _channel.invokeMethod<void>('end', {'activity_id': activityId});
    } on Object {
      // Best effort: Android drops it by itself; iOS keeps it until the next sync or the server ends it (at most 8 hours).
    }
  }

  @override
  Future<void> endAllExcept(Set<String> keep) async {
    try {
      await _channel.invokeMethod<void>('endAllExcept', {'keep': keep.toList()});
    } on Object {
      // Best effort, as [end].
    }
  }

  @override
  Stream<({String activityId, String token})> get pushTokens => _tokens.stream;
}

/// Overridden in main() on iOS / Android when the pilot is switched on (`--dart-define=LOCK_SCREEN_QUESTION=true`).
final lockScreenPlatformProvider = Provider<LockScreenPlatform>((ref) => const NoLockScreen());
