import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/account_provider.dart';
import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../courses/course_models.dart';
import '../periods/period_models.dart';
import '../timetable/personal_timetable.dart';

/// Someone on the friends list (or a request either way), SDD §22.13.
class Friend {
  const Friend({required this.userId, required this.displayName, this.username, this.avatarUrl, this.timetableVisible = true});

  factory Friend.fromJson(Map<String, dynamic> j) => Friend(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    username: j['username'] as String?,
    avatarUrl: j['avatar_url'] as String?,
    timetableVisible: j['timetable_visible'] as bool? ?? true,
  );

  final String userId;
  final String displayName;
  final String? username;
  final String? avatarUrl;

  /// Accepted friends only: false when they set their timetable to private.
  final bool timetableVisible;
}

/// `GET /me/friends`: friends, and pending requests both ways (`incoming_count` for the badge).
class FriendsState {
  const FriendsState({this.friends = const [], this.incoming = const [], this.outgoing = const [], this.incomingCount = 0});

  factory FriendsState.fromJson(Map<String, dynamic> j) {
    List<Friend> list(String k) => [
      for (final f in (j[k] as List<dynamic>? ?? const [])) Friend.fromJson(Map<String, dynamic>.from(f as Map)),
    ];
    final incoming = list('incoming');
    return FriendsState(
      friends: list('friends'),
      incoming: incoming,
      outgoing: list('outgoing'),
      incomingCount: j['incoming_count'] as int? ?? incoming.length,
    );
  }

  final List<Friend> friends;
  final List<Friend> incoming;
  final List<Friend> outgoing;
  final int incomingCount;
}

/// A user's week as others see it (`GET /me/friends/{uid}/timetable`, `timetable` of a public profile).
class FriendTimetable {
  const FriendTimetable({required this.displayName, required this.periods, this.courses = const [], this.entries = const []});

  factory FriendTimetable.fromJson(Map<String, dynamic> j) => FriendTimetable(
    displayName: j['display_name'] as String? ?? '',
    periods: PeriodTable.fromJson(j['periods']),
    courses: [
      for (final c in (j['courses'] as List<dynamic>? ?? const []))
        CourseSummary.fromJson({...Map<String, dynamic>.from(c as Map), 'role': 'student'}),
    ],
    entries: [for (final e in (j['entries'] as List<dynamic>? ?? const [])) PersonalEntry.fromJson(Map<String, dynamic>.from(e as Map))],
  );

  final String displayName;
  final PeriodTable periods;
  final List<CourseSummary> courses;
  final List<PersonalEntry> entries;

  bool get isEmpty => courses.every((c) => c.meetings.isEmpty) && entries.isEmpty;
}

/// `GET /me/friends/pass`: the rotating friend pass shown as a QR code.
class FriendPass {
  const FriendPass({required this.token, required this.stepSeconds, required this.expiresIn, this.username});

  factory FriendPass.fromJson(Map<String, dynamic> j) => FriendPass(
    token: j['token'] as String,
    stepSeconds: j['step_seconds'] as int? ?? 30,
    expiresIn: Duration(milliseconds: (j['expires_in_ms'] as num? ?? 30000).toInt()),
    username: j['username'] as String?,
  );

  final String token;
  final int stepSeconds;

  /// Until the next step, by the server's clock.
  final Duration expiresIn;
  final String? username;
}

/// How the viewer stands with a profile's owner; null [PublicProfile.relationship] = signed out.
enum Relationship {
  self,
  friends,
  outgoing,
  incoming,
  none;

  static Relationship? fromWire(Object? v) => values.where((e) => e.name == v).firstOrNull;
}

/// `GET /users/@{username}`.
class PublicProfile {
  const PublicProfile({
    required this.userId,
    required this.username,
    required this.displayName,
    required this.friendRequestsOpen,
    this.avatarUrl,
    this.relationship,
    this.timetable,
    this.blocked = false,
  });

  factory PublicProfile.fromJson(Map<String, dynamic> j) => PublicProfile(
    userId: j['user_id'] as String,
    username: j['username'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    friendRequestsOpen: j['friend_requests_open'] as bool? ?? true,
    avatarUrl: j['avatar_url'] as String?,
    relationship: Relationship.fromWire(j['relationship']),
    timetable: j['timetable'] is Map ? FriendTimetable.fromJson(Map<String, dynamic>.from(j['timetable'] as Map)) : null,
    blocked: j['blocked'] == true,
  );

  final String userId;
  final String username;
  final String displayName;
  final bool friendRequestsOpen;

  /// Null too when its owner does not show it to this viewer.
  final String? avatarUrl;
  final Relationship? relationship;
  final FriendTimetable? timetable;

  /// The viewer blocked this person (SDD §22.63): no week, no friend action.
  final bool blocked;
}

class FriendsRepository {
  FriendsRepository(this._api);
  final ApiClient _api;

  Future<FriendsState> list() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/friends');
    return FriendsState.fromJson(res.data ?? const {});
  });

  Future<FriendPass> pass() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/friends/pass');
    return FriendPass.fromJson(res.data ?? const {});
  });

  /// Sends a request by `@username` or by a scanned friend pass (exactly one); `accepted` when they had already
  /// asked me.
  Future<({bool accepted, Friend user})> request({String? username, String? pass}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/me/friends/requests',
      data: pass != null ? {'pass': pass} : {'username': normaliseUsername(username ?? '')},
    );
    final d = res.data ?? const {};
    return (accepted: d['status'] == 'accepted', user: Friend.fromJson(Map<String, dynamic>.from(d['user'] as Map)));
  });

  Future<void> accept(String userId) => apiCall(() => _api.dio.post<void>('/me/friends/$userId/accept', data: const <String, Object?>{}));

  /// Unfriend, decline or cancel.
  Future<void> remove(String userId) => apiCall(() => _api.dio.delete<void>('/me/friends/$userId'));

  Future<FriendTimetable> timetable(String userId) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/friends/$userId/timetable');
    return FriendTimetable.fromJson(res.data ?? const {});
  });

  Future<PublicProfile> profile(String username) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/users/@${Uri.encodeComponent(normaliseUsername(username))}');
    return PublicProfile.fromJson(res.data ?? const {});
  });
}

final friendsRepositoryProvider = Provider((ref) => FriendsRepository(ref.watch(apiClientProvider)));

/// The list `GET /me/timetable?friends=1` brought along, while fresh; taken once by [friendsProvider].
final friendsSeedProvider = NotifierProvider<FriendsSeed, ({FriendsState state, DateTime at})?>(FriendsSeed.new);

class FriendsSeed extends Notifier<({FriendsState state, DateTime at})?> {
  @override
  ({FriendsState state, DateTime at})? build() {
    // A seed belongs to one account; drop it when the account changes.
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    return null;
  }

  void offer(FriendsState s) => state = (state: s, at: DateTime.now());

  FriendsState? take() {
    final s = state;
    state = null;
    return s != null && DateTime.now().difference(s.at) < const Duration(seconds: 10) ? s.state : null;
  }
}

/// How old the friends list may get before coming back to the app reloads it.
const friendsResumeMaxAge = Duration(minutes: 5);

/// The timetable read that started with the page brings the list: wait for it (as the course page waits for its
/// ticket) rather than ask a second time. Null when no such read is running or it brought none.
Future<FriendsState?> _seeded(Ref ref) async {
  // ignore: deprecated_member_use
  if (!ref.exists(personalTimetableProvider)) return null;
  try {
    await ref.read(personalTimetableProvider.future);
  } on Object {
    return null;
  }
  return ref.mounted ? ref.read(friendsSeedProvider.notifier).take() : null;
}

/// Reloaded when the app comes back to the foreground, so the request badge on the timetable picks up new requests.
final friendsProvider = AccountFutureProvider<FriendsState>((ref) async {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  var loadedAt = DateTime.now();
  // A tab regains focus often: ask again on return only when the list is a few minutes old.
  final lifecycle = AppLifecycleListener(
    onResume: () {
      if (DateTime.now().difference(loadedAt) >= friendsResumeMaxAge) ref.invalidateSelf();
    },
  );
  ref.onDispose(lifecycle.dispose);
  final state = await _seeded(ref) ?? await ref.watch(friendsRepositoryProvider).list();
  loadedAt = DateTime.now();
  if (ref.mounted) ref.read(friendRequestsSeenProvider.notifier).seen(state.incomingCount);
  return state;
}, retry: noRetry);

/// Requests waiting for an answer as the friends list last said (null until it has loaded this session). The shell
/// badge takes it over the count `GET /me/home` brings, since the list is reloaded after every answer.
final friendRequestsSeenProvider = NotifierProvider<FriendRequestsSeen, int?>(FriendRequestsSeen.new);

class FriendRequestsSeen extends Notifier<int?> {
  @override
  int? build() {
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    return null;
  }

  void seen(int count) => state = count;
}

/// How long a friend's week stays cached after leaving it, so switching between friends doesn't refetch.
/// Pull to refresh still reloads it.
const friendTimetableCacheFor = Duration(minutes: 5);

final friendTimetableProvider = FutureProvider.autoDispose.family<FriendTimetable, String>((ref, userId) async {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  final link = ref.keepAlive();
  final timer = Timer(friendTimetableCacheFor, link.close);
  ref.onDispose(timer.cancel);
  try {
    return await ref.watch(friendsRepositoryProvider).timetable(userId);
  } on Object catch (e) {
    // A failure isn't kept: the next visit tries again.
    link.close();
    // No longer friends: the list that led here is old.
    if (e is AppError && e.code == 'friends.errNotFriends' && ref.mounted) ref.invalidate(friendsProvider);
    rethrow;
  }
}, retry: noRetry);

/// A profile page, answered for whoever is signed in (or nobody).
final publicProfileProvider = FutureProvider.autoDispose.family<PublicProfile, String>((ref, username) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return ref.watch(friendsRepositoryProvider).profile(username);
}, retry: noRetry);

/// The friend's timetable is private: `timetable_visible` false, or the server said so.
bool isTimetableHidden(Object? error) => error is AppError && error.code == 'friends.errTimetableHidden';

// --- Usernames (SDD §22.13, api/src/lib/username.ts) ---

const usernameMin = 3;
const usernameMax = 20;
final _usernameRe = RegExp('^(?!\\.)(?!.*\\.\\.)(?!.*\\.\$)[a-z0-9_.]{$usernameMin,$usernameMax}\$');

/// Trimmed, without one leading `@`, lowercased (as the server stores it).
String normaliseUsername(String raw) => raw.trim().replaceFirst(RegExp('^@'), '').toLowerCase();

/// 3–20 of a–z 0–9 `_` `.`, no leading, trailing or double dot (after [normaliseUsername]).
bool isValidUsername(String name) => _usernameRe.hasMatch(name);

// --- Share links and scanned codes ---

/// `<site>/@username`, with `?pass=` for the QR (a phone camera then opens the profile and can add by pass).
/// [site] ends with `/` (the app's base: the page's `<base href>` on the web).
Uri profileLink(Uri site, String username, {String? pass}) {
  final base = site.path.endsWith('/') ? site : site.replace(path: '${site.path}/');
  final link = base.resolve('@$username');
  return pass == null ? link : link.replace(queryParameters: {'pass': pass});
}

/// What a scanned QR asks for.
sealed class FriendScan {
  const FriendScan();
}

/// A friend pass (with the holder's username when the code was a link).
class ScannedPass extends FriendScan {
  const ScannedPass(this.pass, {this.username});
  final String pass;
  final String? username;
}

/// A plain profile link: open that profile.
class ScannedProfile extends FriendScan {
  const ScannedProfile(this.username);
  final String username;
}

final _passRe = RegExp(r'^[0-9a-fA-F-]{36}\.\d+\.[0-9a-f]{32}$');

/// Parses a scanned value: `…/@name?pass=…` → pass, `…/@name` → profile, a bare pass token → pass; else null.
FriendScan? parseFriendScan(String raw) {
  final text = raw.trim();
  if (_passRe.hasMatch(text)) return ScannedPass(text);
  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  final segment = uri.pathSegments.lastWhere((s) => s.startsWith('@'), orElse: () => '');
  final name = segment.isEmpty ? '' : normaliseUsername(segment);
  final pass = uri.queryParameters['pass']?.trim();
  if (pass != null && pass.isNotEmpty) return ScannedPass(pass, username: isValidUsername(name) ? name : null);
  return isValidUsername(name) ? ScannedProfile(name) : null;
}
