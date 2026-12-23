import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/outbox/outbox.dart';
import '../auth/auth_state.dart';
import '../config/app_config.dart';
import '../config/app_version.dart';
import '../platform/capabilities.dart';
import '../routing/router.dart';
import '../routing/routes.dart';
import '../storage/local_store.dart';
import '../time/clock.dart';
import 'last_route.dart';
import 'play_updates.dart';

/// Whether [version] (`1.2.3`, from `min_app_version`) is above the App's own [header] version. Unreadable = false.
bool isBelowMinVersion(String header, String? version) {
  final own = appHeaderSemver(header);
  final min = version == null ? null : appHeaderSemver('min/$version');
  if (own == null || min == null) return false;
  for (var i = 0; i < 3; i++) {
    if (own[i] != min[i]) return own[i] < min[i];
  }
  return false;
}

/// [required]: the server no longer supports this version (`min_app_version` of GET /config, read at start-up).
/// [ready]: Google Play has downloaded a newer version, installed by a restart.
typedef AppUpdateStatus = ({bool required, bool ready});

/// When Play last asked "update?", and for which version: `{"code": …, "at": <epoch ms>}`.
const updateAskedKey = StoreKey.global('update_asked');

/// Turned down: the same version is not offered again for a week, a newer one not before the next day.
const updateAskAgain = Duration(days: 7);
const updateAskNewer = Duration(days: 1);

/// Newer versions of the App (SDD §22.79). Android asks Google Play once per start: a new version downloads in the
/// background and [AppUpdateStatus.ready] offers the restart; only a version the server no longer supports gets Play's
/// full-screen update. No timer, no polling, no request to our own server.
final appUpdatesProvider = NotifierProvider<AppUpdates, AppUpdateStatus>(AppUpdates.new);

class AppUpdates extends Notifier<AppUpdateStatus> {
  PlayUpdates? get _play => ref.read(playUpdatesProvider);
  RouteMemory? _memory;
  bool _asked = false;

  @override
  AppUpdateStatus build() {
    final router = ref.watch(routerProvider);
    if (keepsLastRoute(ref.watch(platformCapabilitiesProvider))) {
      final memory = _memory = RouteMemory(ref, router);
      ref.onDispose(memory.dispose);
    }
    final play = ref.watch(playUpdatesProvider);
    if (play != null) {
      play.onDownloaded = () => state = (required: state.required, ready: true);
      void onRoute() => _onRoute(router);
      router.routerDelegate.addListener(onRoute);
      ref.onDispose(() {
        router.routerDelegate.removeListener(onRoute);
        play.onDownloaded = null;
      });
    }
    return (required: isBelowMinVersion(ref.watch(appHeaderProvider), ref.watch(appConfigProvider).minAppVersion), ready: false);
  }

  static const _calm = {Routes.home, Routes.courses, Routes.questions, Routes.timetable};

  /// Play's dialog comes up only over a top-level page, with nothing still owed to the server.
  bool _mayAsk(GoRouter router) =>
      ref.read(authStateProvider) is SignedIn &&
      _calm.contains(frontLocation(router.routerDelegate.currentConfiguration).path) &&
      ref.read(outboxProvider).isEmpty;

  void _onRoute(GoRouter router) {
    if (_asked || state.required || !_mayAsk(router)) return;
    _asked = true;
    unawaited(_ask(router));
  }

  Future<void> _ask(GoRouter router) async {
    final info = await _play!.check();
    if (!ref.mounted || info == null) return;
    if (info.downloaded) {
      state = (required: state.required, ready: true);
      return;
    }
    if (!info.available || !info.flexible || !await _due(info.versionCode)) return;
    // The page may have changed while Play answered: the next start asks again.
    if (!ref.mounted || !_mayAsk(router)) return;
    await ref
        .read(localStoreProvider)
        .setString(updateAskedKey, jsonEncode({'code': info.versionCode, 'at': ref.read(clockProvider)().millisecondsSinceEpoch}));
    await _play?.startFlexible();
  }

  Future<bool> _due(int versionCode) async {
    try {
      final raw = await ref.read(localStoreProvider).getString(updateAskedKey);
      if (raw == null) return true;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final age = ref.read(clockProvider)().millisecondsSinceEpoch - (j['at'] as int);
      final wait = j['code'] == versionCode ? updateAskAgain : updateAskNewer;
      return age < 0 || age >= wait.inMilliseconds;
    } on Object {
      return true;
    }
  }

  /// Installs the downloaded version: the app closes, starts again and opens the page it was on. False = Play could not.
  Future<bool> restart() async {
    await _memory?.save();
    final ok = await (_play?.complete() ?? Future.value(false));
    if (!ok && ref.mounted) state = (required: state.required, ready: false);
    return ok;
  }

  /// "Later": the next start offers it again.
  void later() => state = (required: state.required, ready: false);

  /// Play's full-screen update; false where there is none (the caller opens the store page instead).
  Future<bool> updateNow() async {
    final play = _play;
    if (play == null) return false;
    final info = await play.check();
    if (info == null) return false;
    if (info.downloaded) return restart();
    if (!info.inProgress && !(info.available && info.immediate)) return false;
    await _memory?.save();
    return play.startImmediate();
  }
}
