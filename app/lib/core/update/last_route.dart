import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/auth_state.dart';
import '../config/app_version.dart';
import '../platform/capabilities.dart';
import '../storage/local_store.dart';
import '../time/clock.dart';

/// Back to the same page after an update (SDD §22.79). Neither Google Play nor the App Store does this: the updated app
/// starts at its first page. So the phone apps keep the path of the page in front on the device, and the first start of
/// another version opens it again.
///
/// Session scope: signing out, or the session ending, removes it. Only the path (plus `tab`) is kept, never a query
/// that could hold a code.
const lastRouteKey = StoreKey.session('last_route');

/// Older than this, the app starts at Home as usual.
const lastRouteMaxAge = Duration(minutes: 30);

/// Pages never opened again by themselves: exams and the live tab with everything under it, check-in and the projected
/// code, joining, sign-in and the exam browser's pages, profile and share links, and a page this version does not know.
final _never = [
  RegExp(r'^/(login|consent|update|exam-session|exam-ended|exam-code)?$'),
  RegExp(r'^/seb(/|$)'),
  RegExp(r'^/(@|%40)'),
  RegExp(r'^/shared-questions$'),
  RegExp(r'^/teacher-invite$'),
  RegExp(r'^/courses/join$'),
  RegExp(r'^/guest$'),
  RegExp(r'^/courses/[^/]+/(exam|live)(/|$)'),
  RegExp(r'^/courses/[^/]+/attendance/check-in$'),
  RegExp(r'^/courses/[^/]+/attendance/[^/]+/code$'),
];

/// The location of the page in front, pushed pages included (`currentConfiguration.uri` leaves those out).
Uri frontLocation(RouteMatchList config) {
  RouteMatchBase? m = config.matches.lastOrNull;
  while (m is ShellRouteMatch && m.matches.isNotEmpty) {
    m = m.matches.last;
  }
  return m is ImperativeRouteMatch ? frontLocation(m.matches) : config.uri;
}

/// What is kept of [location]; null when it must not be opened again.
String? restorablePath(Uri location) {
  final path = location.path;
  if (_never.any((r) => r.hasMatch(path))) return null;
  final kept = {
    for (final k in const ['tab', 'view']) k: ?location.queryParameters[k],
  };
  return kept.isEmpty ? path : Uri(path: path, queryParameters: kept).toString();
}

typedef SavedRoute = ({String user, String path});

class LastRouteStore {
  const LastRouteStore({this.store = const LocalStore()});
  final LocalStore store;

  Future<void> save({required String user, required String path, required String version, required DateTime now}) =>
      store.setString(lastRouteKey, jsonEncode({'user': user, 'path': path, 'version': version, 'at': now.millisecondsSinceEpoch}));

  Future<void> clear() => store.remove(lastRouteKey);

  /// Read once at start-up, and gone after that. Null on an ordinary start: only another version (an update happened,
  /// from the store or in the app) within [lastRouteMaxAge] opens the page again.
  Future<SavedRoute?> takeAfterUpdate({required String version, required DateTime now}) async {
    final raw = await store.getString(lastRouteKey);
    if (raw == null) return null;
    await clear();
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final age = now.millisecondsSinceEpoch - (j['at'] as int);
      if (j['version'] == version || age < 0 || age > lastRouteMaxAge.inMilliseconds) return null;
      final path = restorablePath(Uri.parse(j['path'] as String));
      return path == null || !path.startsWith('/') || path.startsWith('//') ? null : (user: j['user'] as String, path: path);
    } on Object {
      return null;
    }
  }
}

final lastRouteStoreProvider = Provider<LastRouteStore>((ref) => LastRouteStore(store: ref.watch(localStoreProvider)));

/// What [LastRouteStore.takeAfterUpdate] found before `runApp` (overridden in main()).
final savedRouteProvider = Provider<SavedRoute?>((ref) => null);

/// Hands the saved page to the router once, at the first landing after start-up ([RouteRestore.landing]).
final routeRestoreProvider = Provider<RouteRestore>((ref) => RouteRestore(ref.read(savedRouteProvider)));

class RouteRestore {
  RouteRestore(this._saved);
  SavedRoute? _saved;

  /// The page to open instead of Home. Only the first call with a signed-in account can answer: a deep link or a
  /// notification that brought the app somewhere else has won by then, and so has another account.
  String? landing(SignedIn me, {required bool home}) {
    final s = _saved;
    _saved = null;
    return home && me.examSession == null && s != null && s.user == me.userId ? s.path : null;
  }
}

/// Keeps [lastRouteKey] in step with the page in front: a write on the device per page change, nothing else.
class RouteMemory {
  RouteMemory(this._ref, this._router) {
    _router.routerDelegate.addListener(_onRoute);
  }

  final Ref _ref;
  final GoRouter _router;
  String? _path;

  void _onRoute() {
    final me = _ref.read(authStateProvider);
    if (me is! SignedIn) {
      _path = null; // The session's values are wiped at sign-out.
      return;
    }
    final path = me.examSession == null ? restorablePath(frontLocation(_router.routerDelegate.currentConfiguration)) : null;
    if (path == _path) return;
    _path = path;
    save();
  }

  /// Also called right before a restart for an update, so the page is not too old by then.
  Future<void> save() async {
    final me = _ref.read(authStateProvider);
    final store = _ref.read(lastRouteStoreProvider);
    final path = _path;
    if (path == null || me is! SignedIn) return store.clear();
    await store.save(user: me.userId, path: path, version: _ref.read(appHeaderProvider), now: _ref.read(clockProvider)());
  }

  void dispose() => _router.routerDelegate.removeListener(_onRoute);
}

/// The phone apps only: a reload of the web page keeps its address anyway.
bool keepsLastRoute(PlatformCapabilities p) => p.isMobileApp;
