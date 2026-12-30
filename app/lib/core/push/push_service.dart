import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/notifications/notifications_repository.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../auth/auth_state.dart';
import '../auth/session.dart';
import '../network/api_client.dart';
import '../network/providers.dart';
import '../routing/router.dart';
import '../routing/routes.dart';
import '../storage/local_store.dart';
import '../time/clock.dart';
import 'push_messaging.dart';

/// Messenger of the root MaterialApp: foreground pushes show as a snack bar on whatever page is open.
final rootMessengerKeyProvider = Provider<GlobalKey<ScaffoldMessengerState>>((ref) => GlobalKey<ScaffoldMessengerState>());

/// Push notifications (C-FBK-01, SDD §14.2): registers the device token after sign-in (and again when
/// FCM rotates it), unregisters it on sign-out, and opens a tapped notification's deep link. Watched by
/// the root widget so it lives as long as the app.
///
/// The last registration is remembered on the device, so a cold start registers again only when the token or the
/// account changed, or once a week ([pushReregisterAfter]): that refresh is what keeps the backend's daily cleanup
/// from dropping a device still in use (docs/runbook-push.md §7). With notifications turned off in the system
/// settings the token leaves the account until they are turned on again.
final pushServiceProvider = Provider<PushService>((ref) {
  final s = PushService(ref);
  ref.onDispose(s.dispose);
  unawaited(s.start());
  return s;
});

/// The in-app route of a push, or null when it names none (or something that is not a path). A page this version does
/// not know opens the "please update" page ([Routes.updateNeeded], SDD §22.79). Known are the course pages
/// (`/courses/…`), the review page (`/study`, SDD §22.52), the notification center
/// (`/notifications`) and the account page (`/me`, `/me/<section>`: a teacher application's result, SDD §22.33), never
/// another host or a path escaping it.
String? pushRoute(PushMessage m) {
  final r = m.route;
  if (r == null || !r.startsWith('/') || r == '/') return null;
  if (r.contains('//') || r.contains('..') || r.contains('\\')) return null;
  final uri = Uri.tryParse(r);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
  final known =
      r.startsWith('/courses/') || r == '/me' || r.startsWith('/me/') || r == '/study' || r == '/notifications' || uri.path == '/questions';
  return known ? r : Routes.updateNeeded;
}

final _inClassRoute = RegExp(r'^/courses/[^/]+/(exam/[^/]+|live(/.*)?|attendance/check-in)/?$');

/// Whether [path] is a class or exam in progress: an exam page, a course's live tab (and the
/// pages under it, the projector included), a check-in screen, or the exam-only session.
/// Foreground pushes never toast over these (classroom zero noise); the unread dot still lights
/// and the notice waits in the notification center.
bool isInClassRoute(String path) => path == '/exam-session' || _inClassRoute.hasMatch(path);

/// Whether the user's notify prefs (S-AUTH-02) allow this kind of push. The backend already skips
/// disabled kinds; this only keeps the foreground banner consistent with the settings.
bool pushAllowedByPrefs(NotifyPrefs prefs, String? type) => switch (type) {
  'announcement' => prefs.announcement,
  'activity' => prefs.activityOpen,
  'teacher_application' => prefs.teacherApplication,
  'regrade' || 'feedback' => prefs.scoreChange,
  _ => true,
};

final _tokenShape = RegExp(r'^[A-Za-z0-9_:.-]{20,4096}$');

/// A device registered within this is not registered again on start (FCM: refreshing weekly is enough).
const pushReregisterAfter = Duration(days: 7);

/// After a failed registration, coming back to the app tries again no sooner than this.
const pushRetryAfter = Duration(minutes: 1);

/// SharedPreferences key of the last registration: `{"user": …, "token": …, "at": <epoch ms>}`.
const pushRegistrationKey = StoreKey.global('push_registration');

typedef _Registration = ({String user, String token, int at});

class PushService {
  PushService(this._ref);

  final Ref _ref;
  final _subs = <StreamSubscription<Object?>>[];
  bool _ready = false;
  bool _disposed = false;
  bool _permissionAsked = false;

  /// Who answered "not now" on the welcome page: no prompt of its own for them for the rest of this launch.
  String? _declinedBy;

  /// Done once [start] knows whether push works on this device.
  final _initialized = Completer<void>();
  AppLifecycleListener? _lifecycle;

  /// A registration in flight: a resume, an auth change and a refresh arriving together register once.
  Future<void>? _syncing;

  /// The token registered with the backend, and for whom.
  String? _token;
  String? _tokenUser;

  /// When (ms) and for whom the last registration failed.
  ({String user, int at})? _failed;

  /// A tapped notification waiting for the session bootstrap.
  String? _pendingRoute;

  /// Signed out without [unregister] (the session ended): the device's FCM token is still on the old account.
  bool _dropToken = false;
  bool _unregistered = false;

  PushMessaging get _push => _ref.read(pushMessagingProvider);
  ApiClient get _api => _ref.read(apiClientProvider);

  /// Push is set up and usable on this device.
  bool get available => _ready;

  /// This is the Web App and the browser can show pushes: the notification settings offer a button for it.
  bool get webPushAvailable => _ready && !_push.promptsOnSignIn;

  Future<PushPermission> permissionState() => _push.permissionState();

  /// What a page offering to turn notifications on finds, or null when push is not available on this device.
  Future<PushPermission?> promptState() async {
    await _initialized.future;
    return _ready && !_disposed ? _push.permissionState() : null;
  }

  /// "Not now": [userId] is not prompted by the app itself again until the next launch.
  void declinePrompt(String userId) => _declinedBy = userId;

  /// The "turn on" button of the Web App, see [enable].
  Future<bool> enableWeb() async => webPushAvailable && await enable();

  /// A "turn on notifications" button, native or web: asks for the permission (on the web this must run inside the
  /// click), then registers the token. true when notifications are now on.
  Future<bool> enable() async {
    if (!_ready) return false;
    _permissionAsked = true;
    final granted = await _push.requestPermission();
    if (_disposed || !granted) return false;
    await _sync();
    return true;
  }

  /// The token currently registered with the backend (tests, diagnostics).
  String? get registeredToken => _token;

  Future<void> start() async {
    _ref.listen<AuthState>(authStateProvider, (prev, next) => _onAuth(prev, next));
    var ok = false;
    try {
      ok = await _push.init();
    } finally {
      _ready = ok && !_disposed;
      _initialized.complete();
    }
    if (!_ready) return;
    // A registration that failed (offline, no APNs token yet on iOS) is retried when the app comes back.
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_sync()));
    _subs
      ..add(_push.onTokenRefresh.listen(_onTokenRefresh))
      ..add(_push.onMessageOpenedApp.listen(open))
      ..add(_push.onForegroundMessage.listen(_onForeground));
    final initial = await _push.getInitialMessage();
    if (_disposed) return;
    if (initial != null) open(initial);
    await _sync();
  }

  void _onAuth(AuthState? prev, AuthState next) {
    if (next is SignedOut && prev is! SignedOut) {
      // Signed out without [unregister] (the session ended, or expired while the app was closed): the backend row
      // still sends the old account's notifications here. Deleting the token on the device makes FCM answer
      // UNREGISTERED for it, which removes the row (SDD §14.2); the next sign-in registers a fresh token.
      // After [unregister] (an explicit sign-out) there is nothing left to drop.
      if (!_unregistered) _dropToken = true;
      _token = null;
      _tokenUser = null;
    }
    if (next is SignedIn) _unregistered = false;
    if (prev is AuthUnknown && next is! AuthUnknown) _flushPending();
    unawaited(_sync());
  }

  /// Registers the token for the signed-in user if it is not yet. Calls run one after another, never interleaved.
  Future<void> _sync() {
    final next = (_syncing ?? Future<void>.value()).then((_) => _syncNow());
    // A failed run never blocks the next one.
    _syncing = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> _syncNow() async {
    final auth = _ref.read(authStateProvider);
    if (!_ready || _disposed) return;
    if (_dropToken && auth is SignedOut) {
      _dropToken = false;
      await _forget();
      await _push.deleteToken();
      return;
    }
    if (auth is! SignedIn) return;
    // Asked once per launch (the OS prompts only the first time); later syncs (a resume) read the setting again.
    // A browser is asked only from a button ([enable]); until then this just reads what it has allowed. So is an
    // account on the welcome page, which has that button, and one that said "not now" there.
    final bool permitted;
    if (!_permissionAsked && _push.promptsOnSignIn && !auth.welcome && _declinedBy != auth.userId) {
      _permissionAsked = true;
      permitted = await _push.requestPermission();
    } else {
      permitted = await _push.permissionGranted();
    }
    if (_disposed) return;
    if (!permitted) {
      // Turned off in the system settings: nothing would show, so the account stops sending to this device.
      final last = await _remembered();
      final stale = _token ?? (last?.user == auth.userId ? last?.token : null);
      _token = null;
      _tokenUser = null;
      await _forget();
      if (stale != null) await _delete(stale);
      return;
    }
    if (_tokenUser == auth.userId && _token != null) return;
    final failed = _failed;
    if (failed != null &&
        failed.user == auth.userId &&
        _ref.read(clockProvider)().millisecondsSinceEpoch - failed.at < pushRetryAfter.inMilliseconds) {
      return;
    }
    final token = await _push.getToken();
    if (token == null || _disposed) return;
    final last = await _remembered();
    final now = _ref.read(clockProvider)().millisecondsSinceEpoch;
    if (last != null && last.user == auth.userId && last.token == token && now - last.at < pushReregisterAfter.inMilliseconds) {
      _token = token;
      _tokenUser = auth.userId;
      return;
    }
    await _register(token, auth.userId);
  }

  Future<void> _register(String token, String userId) async {
    // The backend's shape for FCM tokens (a path segment: no '/').
    if (!_tokenShape.hasMatch(token)) return;
    try {
      await _api.dio.put<void>('/me/push-tokens/$token', data: {'platform': _push.platform});
      _failed = null;
      _token = token;
      _tokenUser = userId;
      await _remember((user: userId, token: token, at: _ref.read(clockProvider)().millisecondsSinceEpoch));
    } on Object catch (e) {
      _failed = (user: userId, at: _ref.read(clockProvider)().millisecondsSinceEpoch);
      debugPrint('push token registration failed (${ApiClient.errorOf(e).code})');
    }
  }

  Future<_Registration?> _remembered() async {
    try {
      final raw = await const LocalStore().getString(pushRegistrationKey);
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final (user, token, at) = (m['user'], m['token'], m['at']);
      if (user is! String || token is! String || at is! int) return null;
      return (user: user, token: token, at: at);
    } on Object {
      return null;
    }
  }

  Future<void> _remember(_Registration r) async {
    try {
      await const LocalStore().setString(pushRegistrationKey, jsonEncode({'user': r.user, 'token': r.token, 'at': r.at}));
    } on Object {
      // Best effort: without it the next start registers again.
    }
  }

  Future<void> _forget() async {
    try {
      await const LocalStore().remove(pushRegistrationKey);
    } on Object {
      // Best effort.
    }
  }

  Future<void> _onTokenRefresh(String token) async {
    final auth = _ref.read(authStateProvider);
    if (auth is! SignedIn || token == _token) return;
    final old = _token;
    await _register(token, auth.userId);
    if (old != null && old != token) await _delete(old);
  }

  Future<void> _delete(String token) async {
    try {
      await _api.dio.delete<void>('/me/push-tokens/$token');
    } on Object {
      // Best effort: FCM reports dead tokens and the backend drops them (SDD §14.2).
    }
  }

  /// Sign-out (called while the session is still valid): removes the token from the account and drops
  /// it locally so the next user on this device registers a fresh one.
  Future<void> unregister() async {
    final token = _token;
    _token = null;
    _tokenUser = null;
    _unregistered = true;
    if (!_ready) return;
    await _forget();
    if (token != null) await _delete(token);
    await _push.deleteToken();
  }

  /// A teacher application was decided (SDD §22.33), or a notice about the account's role arrived (it opens the
  /// profile page): re-read the account so the teacher's or student's pages show at once.
  void _refreshAccount(PushMessage m) {
    if (m.type != 'teacher_application' && pushRoute(m) != Routes.profileSection) return;
    if (_ref.read(authStateProvider) is! SignedIn) return;
    unawaited(_ref.read(sessionProvider).refreshMe());
  }

  /// Opens a notification's deep link; waits for the session bootstrap on a cold start.
  void open(PushMessage m) {
    _refreshAccount(m);
    final auth = _ref.read(authStateProvider);
    // The tapped push is an unread notification until it is read: light the dot locally, with
    // no unread-count request; reading it (or the next Home load) settles the dot again.
    if (auth is SignedIn) _ref.read(hasUnreadNotificationsProvider(auth.userId).notifier).markHasUnread();
    final route = pushRoute(m);
    if (route == null) return;
    if (_ref.read(authStateProvider) is AuthUnknown) {
      _pendingRoute = route;
      return;
    }
    _ref.read(routerProvider).go(route);
  }

  void _flushPending() {
    final route = _pendingRoute;
    if (route == null) return;
    _pendingRoute = null;
    // After the router has handled the auth change (splash → courses / login), so ours wins.
    Future<void>.delayed(Duration.zero, () {
      if (!_disposed) _ref.read(routerProvider).go(route);
    });
  }

  void _onForeground(PushMessage m) {
    _refreshAccount(m);
    final auth = _ref.read(authStateProvider);
    if (auth is! SignedIn) return;
    // The notice is kept in the notification center either way: light the unread dot now, so
    // the bell agrees with it even when no toast is shown.
    _ref.read(hasUnreadNotificationsProvider(auth.userId).notifier).markHasUnread();
    if (!pushAllowedByPrefs(auth.notifyPrefs, m.type)) return;
    final router = _ref.read(routerProvider);
    // Classroom zero noise: no toast over a class or exam in progress (or an exam-only session).
    if (auth.examSession != null || isInClassRoute(router.routerDelegate.currentConfiguration.uri.path)) return;
    final overlay = router.routerDelegate.navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    final text = [?m.title, ?m.body].join('\n');
    if (text.isEmpty) return;
    final route = pushRoute(m);
    UToaster(overlay).show(
      text,
      key: const ValueKey('push-foreground'),
      actionLabel: route == null ? null : AppLocalizations.of(overlay.context).pushOpen,
      onAction: route == null ? null : () => open(m),
    );
  }

  void dispose() {
    _disposed = true;
    _lifecycle?.dispose();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
  }
}
