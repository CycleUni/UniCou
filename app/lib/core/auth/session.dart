import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, PaintingBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/exam/exam_draft_store.dart';
import '../../features/outbox/pending_send.dart';
import '../../shared/auth/id_credential.dart';
import '../../shared/auth/passkey_offer.dart';
import '../activity/activity_monitor.dart' show connectivityChangesProvider;
import '../network/api_client.dart';
import '../network/providers.dart';
import '../network/token_store.dart';
import '../push/push_service.dart';
import '../storage/local_store.dart';
import 'auth_state.dart';

/// Why the user was sent back to the login screen; shown there once (SDD §16.6). [examEnded]: an exam-only session
/// (Safe Exam Browser sign-in) is over, and the "exam over, leave SEB" page shows instead of the login. [signOutOwed]:
/// signed out here, but the server has not heard of it yet ([owedSignOutProvider]).
enum SessionNotice { ended, signedOut, signOutOwed, examEnded }

final sessionNoticeProvider = NotifierProvider<SessionNoticeController, SessionNotice?>(SessionNoticeController.new);

class SessionNoticeController extends Notifier<SessionNotice?> {
  @override
  SessionNotice? build() => null;
  void show(SessionNotice n) => state = n;
  void clear() => state = null;
}

/// The site notice as the account's own answers say it (`site_notice` of `GET /me` and a refresh), so a signed-in start asks for
/// no `GET /status`. Null = nothing heard yet; `said` false = it has to be asked for: the server could not be reached, or
/// what it said is old.
typedef AccountNotice = ({bool said, Map<String, dynamic>? notice});

final accountNoticeProvider = NotifierProvider<AccountNoticeController, AccountNotice?>(AccountNoticeController.new);

class AccountNoticeController extends Notifier<AccountNotice?> {
  @override
  AccountNotice? build() {
    // The next account hears its own.
    ref.listen(authStateProvider, (_, a) {
      if (a is SignedOut) state = null;
    });
    return null;
  }

  /// An answer without the key (an older server, another endpoint) says nothing.
  void heard(Map<String, dynamic> account) {
    if (!account.containsKey('site_notice')) return;
    final n = account['site_notice'];
    state = (said: true, notice: n is Map ? Map<String, dynamic>.from(n) : null);
  }

  void unsaid() => state = (said: false, notice: null);
}

/// The one-time sign-in code an exam's start URL carries inside Safe Exam Browser or Take a Test (`?exam_login=`,
/// docs/05-seb-api.md §4). Read from the address the app was opened at, before the router rewrites it.
final examLoginCodeProvider = Provider<String?>((ref) => null);

/// The code in [opened], when the app was opened with one.
String? examLoginCodeIn(Uri opened) {
  final code = opened.queryParameters['exam_login'];
  return code == null || code.isEmpty ? null : code;
}

/// Session lifecycle (M1-F02, SDD §16.6): bootstrap, sign-in, sign-out and the refresh-failure logout.
final sessionProvider = Provider<SessionService>((ref) {
  final service = SessionService(ref);
  // A failed refresh mid-session: clear and go to login with a notice. Ignored while bootstrapping or
  // signed out — a missing session at start-up is not news.
  ref.listen(sessionEndedProvider, (_, _) => service._sessionEnded());
  ref.listen(termsRequiredProvider, (_, _) => service._termsRequired());
  return service;
});

/// Cookie web, watched by the root widget: a sign-out the server has not heard of is sent again when the connection is
/// back and when the page is shown again, which is also how a tab learns that another one signed this browser out.
final owedSignOutProvider = Provider<void>((ref) {
  if (ref.watch(tokenStoreProvider).clientKind != ClientKind.web) return;
  void retry() => unawaited(ref.read(sessionProvider).finishSignOut());
  final net = ref.watch(connectivityChangesProvider).listen((r) {
    if (!r.contains(ConnectivityResult.none)) retry();
  });
  final lifecycle = AppLifecycleListener(onResume: retry);
  ref.onDispose(() {
    unawaited(net.cancel());
    lifecycle.dispose();
  });
});

/// This browser was signed out but the server has not heard of it: the HttpOnly cookies, which only the server can
/// remove, still open the session. Of the browser, not of a person: it says nothing about whose session it was.
const _signOutOwedKey = StoreKey.global('sign_out_owed');

class SessionService {
  SessionService(this._ref);

  final Ref _ref;

  /// The demo has nobody to sign out: its "sign out" starts over with fresh sample data, and is named so.
  bool get startsOver => false;

  ApiClient get _api => _ref.read(apiClientProvider);
  TokenStore get _store => _ref.read(tokenStoreProvider);
  AuthController get _auth => _ref.read(authStateProvider.notifier);
  LocalStore get _local => _ref.read(localStoreProvider);

  /// The session is in cookies this App cannot remove by itself; every other client forgets its tokens.
  bool get _cookies => _store.clientKind == ClientKind.web;

  Future<void> _turn = Future.value();

  /// Cookie web: sign-ins and sign-outs one after another. The answer to a sign-out removes the cookies, whoever's they
  /// are by then, so none may be under way while a sign-in sets new ones.
  Future<T> _inTurn<T>(Future<T> Function() job) {
    if (!_cookies) return job();
    final run = _turn.then((_) => job());
    _turn = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// App start. Throws (network / 5xx) so the splash can offer a retry — an outage is not a logout.
  ///  - nothing stored (native without refresh, same-origin web without `uc_session`) → login;
  ///  - native without a usable access token → refresh, whose answer carries the account: no `/me`;
  ///  - otherwise `GET /me`, with one refresh when the access token has already expired or been revoked.
  Future<void> bootstrap() async {
    try {
      await _bootstrap();
    } on Object {
      _ref.read(accountNoticeProvider.notifier).unsaid();
      rethrow;
    }
  }

  /// The account of a `GET /me` or refresh answer, and the site notice it says.
  SignedIn _account(Map<String, dynamic> j) {
    _ref.read(accountNoticeProvider.notifier).heard(j);
    return SignedIn.fromJson(j);
  }

  Future<void> _bootstrap() async {
    if (await _examLogin()) return;
    // Nobody may come back in on the cookies of someone who signed out, whether or not the server can be told now.
    if (await _inTurn(_finishSignOut) case final done?) {
      _ref.read(sessionNoticeProvider.notifier).show(done ? SessionNotice.signedOut : SessionNotice.signOutOwed);
      return _signedOut();
    }
    if (!await _store.mayHaveSession()) return _signedOut();
    var refreshed = false;
    if (_store.clientKind != ClientKind.web && _store.accessToken == null) {
      final t = await _api.refreshSession();
      if (t == null) return _signedOut();
      if (t.user != null) return _auth.set(_account(t.user!));
      refreshed = true;
    }
    while (true) {
      try {
        final res = await _api.dio.get<Map<String, dynamic>>('/me');
        // Cookie web after a reload with a still-valid access cookie: no refresh happened, so the store has
        // no expiry yet. Record that this run holds a session (the exact expiry is unknown; the cookie's
        // Max-Age governs), so a later expired cookie is refreshed instead of surfacing as an error.
        if (_store.clientKind == ClientKind.web && _store.accessExpiresAt == null) {
          await _store.save(SessionTokens(accessExpiresAt: DateTime.now()));
        }
        final me = _account(res.data!);
        // The documents changed since this account last accepted them: still signed in, the router shows /consent.
        _auth.set(me);
        return;
      } on DioException catch (e) {
        final err = ApiClient.errorOf(e);
        if (err.status != 401 && err.status != 403) rethrow;
        if (refreshed || err.status == 403) return _signedOut();
        final t = await _api.refreshSession();
        if (t == null) return _signedOut();
        if (t.user != null) return _auth.set(_account(t.user!));
        refreshed = true;
      }
    }
  }

  bool _examLoginTried = false;

  /// Opened by Safe Exam Browser or Take a Test with a sign-in code: trade it for a session (once per run). A code
  /// already used or too old (the exam browser reloading its start page) is no error: the usual start-up follows.
  Future<bool> _examLogin() async {
    final code = _ref.read(examLoginCodeProvider);
    if (code == null || _examLoginTried) return false;
    _examLoginTried = true;
    try {
      await _startSession('/seb/login', {'code': code});
      return true;
    } on Object {
      return false;
    }
  }

  /// `POST /auth/login` (C-AUTH-01). Errors are AppErrors for the form.
  Future<void> login({required String email, required String password}) =>
      _startSession('/auth/login', {'email': email, 'password': password});

  /// `POST /auth/google`: a Google ID token (GIS on the web, google_sign_in on iOS / Android) and its nonce. Creates
  /// the account on first use (201) or signs into / links the one with that address.
  Future<void> googleSignIn({required IdCredential credential}) => _startSession('/auth/google', credential.toBody(withName: false));

  /// `POST /auth/apple` (SDD §22.15): an Apple identity token, its nonce and, on the first authorization, the name.
  /// Like Google: creates the account on first use or signs into / links the one with that address.
  Future<void> appleSignIn({required IdCredential credential}) => _startSession('/auth/apple', credential.toBody());

  /// `POST /auth/passkey/options` (AUTH_BACKEND=uniauth): a challenge any CycleUni passkey may answer, once, within 10 minutes.
  Future<PasskeyChallenge> passkeyChallenge() => apiCall(() async {
    final data = (await _api.dio.post<Map<String, dynamic>>('/auth/passkey/options')).data!;
    return (id: data['challenge_id'] as String, options: Map<String, dynamic>.from(data['options'] as Map));
  });

  /// `POST /auth/passkey`: the passkey's answer to [passkeyChallenge]. iOS / Android only; the web signs in on CycleUni's page.
  Future<void> passkeySignIn({required String challengeId, required Map<String, dynamic> response}) =>
      _startSession('/auth/passkey', {'challenge_id': challengeId, 'response': response});

  /// `POST /auth/sso/exchange` (SDD §22.20): the one-time code the school sign-in handed back to the app, with this
  /// run's PKCE verifier. Native only; on the web the callback itself sets the session cookies.
  Future<void> schoolSignIn({required String code, required String verifier}) =>
      _startSession('/auth/sso/exchange', {'code': code, 'code_verifier': verifier}, withClient: false);

  /// `POST /auth/uniauth/exchange` (AUTH_BACKEND=uniauth): the code CycleUni's sign-in page handed back, with this run's
  /// PKCE verifier and the redirect URI the trip used.
  Future<void> accountCenterSignIn({required String code, required String verifier, required String redirectUri}) =>
      _startSession('/auth/uniauth/exchange', {'code': code, 'code_verifier': verifier, 'redirect_uri': redirectUri});

  /// `POST /auth/reauth`: prove this account again (`google` / `apple` + [credential], or `sso` + [password]); the
  /// answer is a new session with a fresh sign-in time that replaces this one. Errors are AppErrors for the dialog.
  Future<void> reauthenticate({required String provider, IdCredential? credential, String? password}) => _startSession('/auth/reauth', {
    'provider': provider,
    ...?credential?.toBody(withName: false),
    'password': ?password,
  }, withClient: false);

  /// `POST /auth/reauth/passkey/options`: what a passkey of this account signs to confirm it.
  Future<PasskeyChallenge> passkeyReauthChallenge() => apiCall(() async {
    final data = (await _api.dio.post<Map<String, dynamic>>('/auth/reauth/passkey/options')).data!;
    return (id: data['challenge_id'] as String, options: Map<String, dynamic>.from(data['options'] as Map));
  });

  /// The same as [reauthenticate], with a passkey's answer to [passkeyReauthChallenge].
  Future<void> reauthenticateWithPasskey({required String challengeId, required Map<String, dynamic> response}) =>
      _startSession('/auth/reauth', {'provider': 'passkey', 'challenge_id': challengeId, 'response': response}, withClient: false);

  /// The same with a new sign-in on CycleUni's page (shared accounts): its one-time code (PKCE), and the redirect URI the trip used.
  Future<void> reauthenticateAtAccountCenter({required String code, required String verifier, required String redirectUri}) =>
      _startSession('/auth/reauth', {
        'provider': 'account_center',
        'code': code,
        'code_verifier': verifier,
        'redirect_uri': redirectUri,
      }, withClient: false);

  /// `POST /auth/rebind`: after a Google / Apple sign-in hit an account linked to another identity of that provider
  /// (409 with `rebind_token`), prove the account with one of its current methods (`google` / `apple` + [credential],
  /// or `sso` + [password]); the identity is switched and a session starts. Errors are AppErrors for the dialog.
  Future<void> rebind({required String token, required String provider, IdCredential? credential, String? password}) =>
      _startSession('/auth/rebind', {
        'rebind_token': token,
        'proof': {'provider': provider, ...?credential?.toBody(withName: false), 'password': ?password},
      });

  /// `PATCH /me` (S-AUTH-02, C-AUTH-05): only the given fields; the answer is the whole account.
  /// [schoolId]: a school id picks it, `null` clears it, omitted leaves it (the response carries the user's new effective periods).
  Future<void> updateMe({
    String? displayName,
    Object? defaultStudentNo = _unset,
    String? locale,
    Map<String, bool>? notifyPrefs,
    Object? schoolId = _unset,
    Object? username = _unset,
    TimetableVisibility? timetableVisibility,
    bool? friendRequestsOpen,
    String? dismissHint,
  }) async {
    try {
      final res = await _api.dio.patch<Map<String, dynamic>>(
        '/me',
        data: {
          'display_name': ?displayName,
          if (!identical(defaultStudentNo, _unset)) 'default_student_no': defaultStudentNo,
          'locale': ?locale,
          if (!identical(schoolId, _unset)) 'school_id': schoolId,
          'notify_prefs': ?notifyPrefs,
          if (!identical(username, _unset)) 'username': username,
          'timetable_visibility': ?timetableVisibility?.name,
          'friend_requests_open': ?friendRequestsOpen,
          'dismiss_hint': ?dismissHint,
        },
      );
      if (_ref.read(authStateProvider) is SignedIn) _auth.set(SignedIn.fromJson(res.data!));
    } on DioException catch (e) {
      throw ApiClient.errorOf(e);
    }
  }

  static const _unset = Object();

  /// Re-reads `GET /me` (a teacher application decided elsewhere, SDD §22.33): an approval switches the app to the
  /// teacher's pages at once. Best effort: a failure keeps what is shown. Keeps the app-only [SignedIn.welcome].
  Future<void> refreshMe() async {
    final before = _ref.read(authStateProvider);
    if (before is! SignedIn) return;
    try {
      final me = _account((await _api.dio.get<Map<String, dynamic>>('/me')).data!);
      final now = _ref.read(authStateProvider);
      if (now is SignedIn && now.userId == me.userId) _auth.set(me.copyWith(welcome: now.welcome && me.role == GlobalRole.student));
    } on DioException {
      // Offline or the session ended (that path signs out on its own).
    }
  }

  DateTime? _lastSync;

  /// `POST /me/sync`: the account center's name, picture, address, language and username as they are now (they are changed there
  /// only). At most once a minute; offline or refused leaves the account as it was.
  Future<void> syncMe() async {
    final before = _ref.read(authStateProvider);
    if (before is! SignedIn) return;
    final last = _lastSync;
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 1)) return;
    _lastSync = DateTime.now();
    try {
      final me = SignedIn.fromJson((await _api.dio.post<Map<String, dynamic>>('/me/sync')).data!);
      final now = _ref.read(authStateProvider);
      if (now is SignedIn && now.userId == me.userId) _auth.set(me.copyWith(welcome: now.welcome && me.role == GlobalRole.student));
    } on DioException {
      // Offline or the session ended (that path signs out on its own).
    }
  }

  /// `POST /me/teacher-application` (SDD §22.33): [schoolId] null = the school is not in the list; nothing else is sent
  /// (the reviewer sees the account's own name and email). Throws AppErrors.
  /// True when it was approved on the spot (a school's staff mail domain, SDD §22.42): the account, now a teacher, is
  /// read again before this returns.
  Future<bool> applyForTeacher({required String? schoolId, String? invite}) async {
    final res = await apiCall(
      () => _api.dio.post<Map<String, dynamic>>('/me/teacher-application', data: {'school_id': schoolId, 'invite': ?invite}),
    );
    _setApplication(res.data);
    final approved = TeacherApplicationState.fromJson(res.data).status == TeacherApplicationStatus.approved;
    if (approved) await refreshMe();
    return approved;
  }

  /// `POST /me/teacher-invite/open` (SDD §22.114): the school an invitation link is for. Throws AppErrors.
  Future<SchoolRef> openTeacherInvite(String token) async {
    final res = await apiCall(() => _api.dio.post<Map<String, dynamic>>('/me/teacher-invite/open', data: {'token': token}));
    return SchoolRef.fromJson(Map<String, dynamic>.from(res.data!['school'] as Map));
  }

  /// `DELETE /me/teacher-application`: withdraws the waiting application. Throws AppErrors.
  Future<void> withdrawTeacherApplication() async {
    final res = await apiCall(() => _api.dio.delete<Map<String, dynamic>>('/me/teacher-application'));
    _setApplication(res.data);
  }

  void _setApplication(Map<String, dynamic>? data) {
    final me = _ref.read(authStateProvider);
    if (me is SignedIn) _auth.set(me.copyWith(teacherApplication: TeacherApplicationState.fromJson(data), welcome: false));
  }

  /// Home asked the first-sign-in question (applied or skipped): never again this session.
  void finishWelcome() {
    final me = _ref.read(authStateProvider);
    if (me is SignedIn && me.welcome) _auth.set(me.copyWith(welcome: false));
  }

  /// `POST /me/terms` for a sign-in that has not accepted the current version yet: the login page says signing in
  /// is agreeing. `version` is the one the account carries; on `auth.errTermsOutdated` (bumped in between) the
  /// account is re-read and the new version sent once. Throws AppErrors.
  Future<SignedIn> _acceptTerms(SignedIn me) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final res = await _api.dio.post<Map<String, dynamic>>('/me/terms', data: {'version': me.termsVersion});
        return SignedIn.fromJson(res.data!);
      } on DioException catch (e) {
        final err = ApiClient.errorOf(e);
        if (err.code != 'auth.errTermsOutdated' || attempt > 0) throw err;
        try {
          me = _account((await _api.dio.get<Map<String, dynamic>>('/me')).data!);
        } on DioException {
          throw err;
        }
        if (me.termsAccepted) return me;
      }
    }
  }

  /// The consent page (`/consent`, SDD §16.6): the signed-in account accepts the version it was shown. On
  /// `auth.errTermsOutdated` (bumped while the page was open) the account is re-read so the page shows the new
  /// version, and the error is thrown for the user to review it again. Throws AppErrors.
  Future<void> acceptTerms() async {
    final me = _ref.read(authStateProvider);
    if (me is! SignedIn) return;
    try {
      final res = await _api.dio.post<Map<String, dynamic>>('/me/terms', data: {'version': me.termsVersion});
      _auth.set(SignedIn.fromJson(res.data!));
    } on DioException catch (e) {
      final err = ApiClient.errorOf(e);
      if (err.code == 'auth.errTermsOutdated') {
        try {
          _auth.set(_account((await _api.dio.get<Map<String, dynamic>>('/me')).data!));
        } on DioException {
          // The page keeps the old version; the next try answers 409 again and re-reads.
        }
      }
      throw err;
    }
  }

  /// The API refused a call until the (new) terms are accepted: they changed mid-session. Stay signed in; the
  /// account is re-read for the new version and the router moves to `/consent`.
  Future<void> _termsRequired() async {
    final current = _ref.read(authStateProvider);
    if (current is! SignedIn || !current.termsAccepted) return;
    SignedIn me;
    try {
      me = _account((await _api.dio.get<Map<String, dynamic>>('/me')).data!);
    } on DioException {
      me = current;
    }
    if (_ref.read(authStateProvider) is! SignedIn) return;
    // `GET /me` may still say accepted for a moment (replica lag); the 403 is what counts.
    _auth.set(me.termsAccepted ? me.copyWith(termsAccepted: false) : me);
  }

  /// Signing out here always succeeds. When the server cannot be told, the other clients have forgotten their tokens and
  /// the family expires on its own; the cookie web owes it the sign-out ([finishSignOut]).
  Future<void> logout() async {
    final me = _ref.read(authStateProvider);
    await _inTurn(() async {
      // Written down first: the page may be closed or reloaded before the answer. Without storage it is not owed.
      final kept = _cookies && await _local.setBool(_signOutOwedKey, true);
      // While the session still authenticates the DELETE (C-FBK-01).
      await _unregisterPush();
      final done = await _sendSignOut();
      if (kept && done) await _local.remove(_signOutOwedKey);
      await _store.clear();
      await _clearLocalData(userId: me is SignedIn ? me.userId : null);
      _ref.read(sessionNoticeProvider.notifier).show(kept && !done ? SessionNotice.signOutOwed : SessionNotice.signedOut);
      _auth.set(const SignedOut());
    });
  }

  /// `POST /auth/logout`. True once the server holds no such session: it ended it, or knows none (401).
  Future<bool> _sendSignOut() async {
    // The access cookie is gone within minutes, the refresh cookie that brings the session back only after weeks. So a
    // 401 counts only after a refresh was refused too, which the refresh interceptor tries for a run that holds a session.
    if (_cookies && _store.accessExpiresAt == null) await _store.save(SessionTokens(accessExpiresAt: DateTime.now()));
    try {
      await _api.dio.post<void>('/auth/logout', data: const <String, Object?>{});
      return true;
    } on DioException catch (e) {
      return ApiClient.errorOf(e).status == 401;
    }
  }

  /// Sends the sign-out this browser owes the server, if any; it stays owed when that fails.
  Future<void> finishSignOut() => _inTurn(_finishSignOut);

  /// Null = none was owed, else whether the server has it now. Only [_inTurn].
  Future<bool?> _finishSignOut() async {
    if (!_cookies || await _local.getBool(_signOutOwedKey, fresh: true) != true) return null;
    final notice = _ref.read(sessionNoticeProvider.notifier);
    // Another tab signed this browser out: this one shows that person's pages on the same cookies.
    if (_ref.read(authStateProvider) is SignedIn) {
      notice.show(SessionNotice.signOutOwed);
      await _signedOut();
    }
    final done = await _sendSignOut();
    await _store.clear();
    if (done) {
      await _local.remove(_signOutOwedKey);
      if (_ref.read(sessionNoticeProvider) == SessionNotice.signOutOwed) notice.show(SessionNotice.signedOut);
    }
    return done;
  }

  /// Before leaving for a sign-in page that comes back with the new cookies already set (a school's, on the web): the App
  /// that starts then could not tell them from the old ones, so a sign-out still owed has to reach the server first. Throws.
  Future<void> beforeSignInElsewhere() async {
    if (await _inTurn(_finishSignOut) == false) throw const AppError(code: 'common.errUnavailable');
  }

  /// `POST /auth/logout-all` — needs a recent sign-in (401 `auth.errRecentSignInRequired` otherwise). A failure is thrown
  /// and leaves the person signed in, so no sign-out is ever owed; the same goes for [deleteAccount].
  Future<void> logoutAll() async {
    final me = _ref.read(authStateProvider);
    await apiCall(() => _api.dio.post<void>('/auth/logout-all'));
    await _unregisterPush();
    await _store.clear();
    await _clearLocalData(userId: me is SignedIn ? me.userId : null);
    _ref.read(sessionNoticeProvider.notifier).show(SessionNotice.signedOut);
    _auth.set(const SignedOut());
  }

  /// `DELETE /me` (SDD §22.15): the account and its personal data go; then signed out here. Throws on refusal
  /// (`auth.errDeleteOwnsCourses`, `auth.errRecentSignInRequired`) with nothing changed.
  Future<void> deleteAccount() async {
    await _unregisterPush();
    final me = _ref.read(authStateProvider);
    await apiCall(() => _api.dio.delete<void>('/me'));
    await _store.clear();
    // The account is gone: its pending sends go with it, unlike a plain sign-out (D13).
    await _clearLocalData(userId: me is SignedIn ? me.userId : null, keepPendingOutbox: false);
    // The account is gone: so are its own settings on this device (class reminders, an unfinished course copy).
    if (me is SignedIn) await _ref.read(localStoreProvider).clearUser(me.userId);
    _ref.read(sessionNoticeProvider.notifier).show(SessionNotice.signedOut);
    _auth.set(const SignedOut());
  }

  /// What stays on the device after the user leaves: the signed-in person's own local data goes, whatever the way out
  /// (sign-out, sign-out everywhere, account deletion, a session that ended on its own): the session scope
  /// ([LocalStore.clearSession]) and, unless [keepExamDrafts], the exam drafts.
  ///
  /// [keepExamDrafts] is for a session that ended on its own (expired refresh): a student mid-exam who is sent back
  /// to sign-in must find the answers they typed. Drafts are keyed by user, so nobody else can open them, and the
  /// next explicit sign-out removes them.
  ///
  /// Pending outbox entries are kept across sign-out and a session ending (D13): a hand-in still waiting for the
  /// connection must not vanish silently because the session did. They are keyed by user and only restored —
  /// and sent — when that same user signs in again; settled entries are pruned here. Account deletion passes
  /// [keepPendingOutbox] false.
  Future<void> _clearLocalData({String? userId, bool keepExamDrafts = false, bool keepPendingOutbox = true}) async {
    try {
      final uid =
          userId ??
          switch (_ref.read(authStateProvider)) {
            SignedIn(:final userId) => userId,
            _ => null,
          };
      final outbox = _ref.read(outboxStoreProvider);
      if (keepPendingOutbox && uid != null && uid.isNotEmpty) {
        // Pending entries stay in the user's own scope; settled ones are pruned.
        final entries = await outbox.all(userId: uid);
        for (final e in entries) {
          if (!e.pending) await outbox.remove(e.send.targetId, userId: uid);
        }
      } else if (!keepPendingOutbox) {
        await outbox.clearAll(userId: uid);
      }
      await _ref.read(localStoreProvider).clearSession();
      await outbox.clearAll();
      final drafts = _ref.read(examDraftStoreProvider);
      if (!keepExamDrafts) await (uid != null && uid.isNotEmpty ? drafts.clearForUser(uid) : drafts.clearAll());
      if (!keepExamDrafts) {
        // The exam's own marks go with its drafts (a session that ended mid-exam keeps both): the proctoring-notice
        // acknowledgement and the started-run record would otherwise pile up for good.
        final local = _ref.read(localStoreProvider);
        await local.clearPrefix(LocalScope.global, 'exam_monitor_ack.');
        if (uid != null && uid.isNotEmpty) await local.clearPrefix(LocalScope.user, 'exam_started.', userId: uid);
      }
    } on Object {
      // Best effort: signing out must not fail on storage.
    }
    try {
      // Pictures of the last person's course must not show to the next one.
      PaintingBinding.instance.imageCache.clear();
    } on Object {
      // No binding (headless): nothing is cached.
    }
  }

  /// Best effort: a failure must never block signing out.
  Future<void> _unregisterPush() async {
    try {
      await _ref.read(pushServiceProvider).unregister();
    } on Object {
      // Ignored.
    }
  }

  Future<void> _startSession(String path, Map<String, Object?> body, {bool withClient = true}) =>
      _inTurn(() => _signIn(path, body, withClient: withClient));

  Future<void> _signIn(String path, Map<String, Object?> body, {required bool withClient}) async {
    // The last person's session first. If that fails, the new cookies replace theirs all the same.
    await _finishSignOut();
    try {
      final res = await _api.dio.post<Map<String, dynamic>>(path, data: {...body, if (withClient) 'client': _store.clientKind.wire});
      final data = res.data!;
      await _store.save(SessionTokens.fromJson(data));
      // The cookies are the new session's now: a sign-out sent from here on would end that one.
      if (_cookies) await _local.remove(_signOutOwedKey);
      var me = SignedIn.fromJson(Map<String, dynamic>.from(data['user'] as Map));
      if (!me.termsAccepted) {
        try {
          me = await _acceptTerms(me);
        } on Object {
          // Not accepted, so not signed in: the form shows the error and the next try starts over.
          await _store.clear();
          rethrow;
        }
      }
      _ref.read(sessionNoticeProvider.notifier).clear();
      // A brand-new account (201) of a student: Home asks once whether they are a teacher (SDD §22.33).
      if (res.statusCode == 201 && me.role == GlobalRole.student && me.teacherApplication.status == TeacherApplicationStatus.none) {
        me = me.copyWith(welcome: true);
      }
      _auth.set(me);
    } on DioException catch (e) {
      throw ApiClient.errorOf(e);
    }
  }

  static final _deleteRequested = StoreKey.global('delete_requested');

  /// The person went to the account center to delete the account. The app is not told when that succeeds, only that the
  /// session ends, so the intent is noted here and [_wipeIfDeleted] finishes the clean-up once the session is gone.
  Future<void> deletionRequested() async {
    final me = _ref.read(authStateProvider);
    if (me is SignedIn) await _ref.read(localStoreProvider).setString(_deleteRequested, me.userId);
  }

  /// When the session ends after [deletionRequested] for the same user, the account is treated as deleted: its own
  /// settings, pending sends and exam drafts go too (as in [deleteAccount]). A person who changed their mind and merely
  /// got signed out loses only what a sign-out would have kept, which the server holds anyway.
  Future<void> _wipeIfDeleted(String? uid) async {
    try {
      final local = _ref.read(localStoreProvider);
      final marked = await local.getString(_deleteRequested);
      await local.remove(_deleteRequested);
      if (uid == null || uid.isEmpty || marked != uid) return;
      await _ref.read(outboxStoreProvider).clearAll(userId: uid);
      await _ref.read(examDraftStoreProvider).clearForUser(uid);
      await local.clearUser(uid);
    } on Object {
      // Best effort.
    }
  }

  Future<void> _signedOut() async {
    final me = _ref.read(authStateProvider);
    await _store.clear();
    final uid = me is SignedIn ? me.userId : null;
    await _clearLocalData(userId: uid, keepExamDrafts: true);
    await _wipeIfDeleted(uid);
    _auth.set(const SignedOut());
  }

  Future<void> _sessionEnded() async {
    final me = _ref.read(authStateProvider);
    if (me is! SignedIn) return;
    await _store.clear();
    await _clearLocalData(userId: me.userId, keepExamDrafts: true);
    await _wipeIfDeleted(me.userId);
    _ref.read(sessionNoticeProvider.notifier).show(me.examSession == null ? SessionNotice.ended : SessionNotice.examEnded);
    _auth.set(const SignedOut());
  }

  /// `POST /seb/short-login` (docs/05-seb-api.md §4.3): the short code a student types inside the exam browser, from
  /// their own signed-in device; starts the exam-only session. Errors are AppErrors for the form.
  Future<void> examShortLogin({required String activityId, required String code}) =>
      _startSession('/seb/short-login', {'activity_id': activityId, 'code': code});
}
