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
import 'store_updates.dart';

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

/// When an update was last offered, and which: `{"code": …, "at": <epoch ms>}`. The code is Play's version code (saved
/// when Play asks) or the App Store's version (saved when its notice is answered).
const updateAskedKey = StoreKey.global('update_asked');

/// Turned down: the same version is not offered again for a week, a newer one not before the next day.
const updateAskAgain = Duration(days: 7);
const updateAskNewer = Duration(days: 1);

Future<void> _remember(Ref ref, Object code) => ref
    .read(localStoreProvider)
    .setString(updateAskedKey, jsonEncode({'code': code, 'at': ref.read(clockProvider)().millisecondsSinceEpoch}));

/// Whether [code] (see [updateAskedKey]) may be offered now.
Future<bool> _due(Ref ref, Object code) async {
  try {
    final raw = await ref.read(localStoreProvider).getString(updateAskedKey);
    if (raw == null) return true;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    final age = ref.read(clockProvider)().millisecondsSinceEpoch - (j['at'] as int);
    final wait = j['code'] == code ? updateAskAgain : updateAskNewer;
    return age < 0 || age >= wait.inMilliseconds;
  } on Object {
    return true;
  }
}

/// Newer versions of the App (SDD §22.79). Android asks Google Play once per start: a new version downloads in the
/// background and [AppUpdateStatus.ready] offers the restart; only a version the server no longer supports gets Play's
/// full-screen update. iOS asks the App Store once per start ([appStoreNoticeProvider]). No timer, no polling, no
/// request to our own server.
final appUpdatesProvider = NotifierProvider<AppUpdates, AppUpdateStatus>(AppUpdates.new);

class AppUpdates extends Notifier<AppUpdateStatus> {
  PlayUpdates? get _play => ref.read(playUpdatesProvider);
  RouteMemory? _memory;
  bool _asked = false;

  /// Kept past a new router (another account took over): Play says only once that the download is done.
  bool _ready = false;

  @override
  AppUpdateStatus build() {
    listenSelf((_, next) => _ready = next.ready);
    final router = ref.watch(routerProvider);
    if (keepsLastRoute(ref.watch(platformCapabilitiesProvider))) {
      final memory = _memory = RouteMemory(ref, router);
      ref.onDispose(memory.dispose);
    }
    final play = ref.watch(playUpdatesProvider);
    play?.onDownloaded = () => state = (required: state.required, ready: true);
    if (play != null || ref.watch(storeUpdatesProvider) != null) {
      void onRoute() => _onRoute(router);
      router.routerDelegate.addListener(onRoute);
      ref.onDispose(() {
        router.routerDelegate.removeListener(onRoute);
        play?.onDownloaded = null;
      });
    }
    // Listened to, not watched: the fresh config replaces the saved one on every start, and a rebuild would lose the page
    // [RouteMemory] holds.
    final header = ref.watch(appHeaderProvider);
    final minVersion = appConfigProvider.select((c) => c.minAppVersion);
    ref.listen(minVersion, (_, min) => state = (required: isBelowMinVersion(header, min), ready: state.ready));
    return (required: isBelowMinVersion(header, ref.read(minVersion)), ready: _ready);
  }

  static const _calm = {Routes.home, Routes.courses, Routes.questions, Routes.timetable};

  /// An update is asked about only on a top-level page (Play's dialog comes up over it), with nothing still owed to the
  /// server.
  bool _mayAsk(GoRouter router) =>
      ref.read(authStateProvider) is SignedIn &&
      _calm.contains(frontLocation(router.routerDelegate.currentConfiguration).path) &&
      ref.read(outboxProvider).isEmpty;

  void _onRoute(GoRouter router) {
    if (_asked || state.required || !_mayAsk(router)) return;
    _asked = true;
    unawaited(_play == null ? ref.read(appStoreNoticeProvider.notifier).ask() : _ask(router));
  }

  Future<void> _ask(GoRouter router) async {
    final info = await _play!.check();
    if (!ref.mounted || info == null) return;
    if (info.downloaded) {
      state = (required: state.required, ready: true);
      return;
    }
    if (!info.available || !info.flexible || !await _due(ref, info.versionCode)) return;
    // The page may have changed while Play answered: the next start asks again.
    if (!ref.mounted || !_mayAsk(router)) return;
    await _remember(ref, info.versionCode);
    await _play?.startFlexible();
  }

  /// Installs the downloaded version: the app closes, starts again and opens the page it was on. False = Play could not.
  Future<bool> restart() async {
    await _memory?.save();
    final ok = await (_play?.complete() ?? Future.value(false));
    if (!ok && ref.mounted) state = (required: state.required, ready: false);
    return ok;
  }

  /// Before leaving for the store page, so the updated App can open this page again.
  Future<void> savePage() => _memory?.save() ?? Future.value();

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

/// iOS: the newer version the App Store has, shown as a notice; null = none. Apart from [appUpdatesProvider], which
/// holds Google Play's state: this one is kept for the whole run.
final appStoreNoticeProvider = NotifierProvider<AppStoreNotice, String?>(AppStoreNotice.new);

class AppStoreNotice extends Notifier<String?> {
  @override
  String? build() => null;

  /// Offered when the store's version is above the App's own and this iOS can install it.
  Future<void> ask() async {
    final store = ref.read(storeUpdatesProvider);
    final listing = await store?.lookup();
    if (!ref.mounted || listing == null) return;
    if (!isBelowMinVersion(ref.read(appHeaderProvider), _threeParts(listing.version))) return;
    // `Version 17.2 (Build …)`; unreadable = offer.
    final os = RegExp(r'\d+(?:\.\d+)*').firstMatch(store!.osVersion ?? '')?[0];
    final minOs = listing.minimumOsVersion;
    if (os != null && minOs != null && isBelowMinVersion('os/${_threeParts(os)}', _threeParts(minOs))) return;
    if (await _due(ref, listing.version) && ref.mounted) state = listing.version;
  }

  /// `15` / `15.0` as the semver comparison reads it.
  static String _threeParts(String version) => [...version.split('.'), '0', '0'].take(3).join('.');

  /// "Later" or "Update": hidden for this run, and that version stays quiet for a while.
  Future<void> dismiss() async {
    final version = state;
    if (version == null) return;
    state = null;
    await _remember(ref, version);
  }
}
