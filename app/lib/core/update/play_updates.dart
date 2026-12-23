import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/capabilities.dart';

/// What Google Play knows about a newer version of this app.
class PlayUpdateInfo {
  const PlayUpdateInfo({
    this.available = false,
    this.inProgress = false,
    this.downloaded = false,
    this.versionCode = 0,
    this.flexible = false,
    this.immediate = false,
  });

  final bool available;

  /// An immediate update was started and left; it has to be started again.
  final bool inProgress;

  /// Downloaded in the background; installed by [PlayUpdates.complete].
  final bool downloaded;
  final int versionCode;
  final bool flexible;
  final bool immediate;
}

/// Google Play in-app updates (android/…/PlayUpdates.kt, `com.google.android.play:app-update`). Behind an interface so
/// tests use a fake. Every call may fail (an app Play did not install, no Play services): failures read as "nothing".
abstract class PlayUpdates {
  /// Null when Play cannot answer.
  Future<PlayUpdateInfo?> check();

  /// Play's own dialog asks; true = accepted, and the download goes on in the background.
  Future<bool> startFlexible();

  /// Play's full-screen update; on success Play restarts the app itself.
  Future<bool> startImmediate();

  /// Installs a downloaded update: the app is closed and started again. False when Play could not.
  Future<bool> complete();

  /// Called when a background download has finished.
  set onDownloaded(void Function()? callback);
}

class MethodChannelPlayUpdates implements PlayUpdates {
  MethodChannelPlayUpdates() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'downloaded') _onDownloaded?.call();
    });
  }

  static const _channel = MethodChannel('com.cycleuni.unicou/app_update');
  void Function()? _onDownloaded;

  @override
  set onDownloaded(void Function()? callback) => _onDownloaded = callback;

  @override
  Future<PlayUpdateInfo?> check() async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('check');
      if (m == null) return null;
      return PlayUpdateInfo(
        available: m['available'] == true,
        inProgress: m['in_progress'] == true,
        downloaded: m['downloaded'] == true,
        versionCode: (m['version_code'] as num?)?.toInt() ?? 0,
        flexible: m['flexible'] == true,
        immediate: m['immediate'] == true,
      );
    } on Object {
      return null;
    }
  }

  @override
  Future<bool> startFlexible() => _ask('startFlexible');

  @override
  Future<bool> startImmediate() => _ask('startImmediate');

  @override
  Future<bool> complete() async {
    try {
      await _channel.invokeMethod<void>('complete');
      return true;
    } on Object {
      return false;
    }
  }

  Future<bool> _ask(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on Object {
      return false;
    }
  }
}

/// Null where there are no in-app updates (iOS, the web).
final playUpdatesProvider = Provider<PlayUpdates?>(
  (ref) => ref.watch(platformCapabilitiesProvider).isAndroid ? MethodChannelPlayUpdates() : null,
);
