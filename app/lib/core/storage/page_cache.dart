import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/seb/exam_browser.dart';
import '../auth/auth_state.dart';
import '../auth/exam_login.dart';
import '../config/env.dart';
import '../time/clock.dart';
import 'local_store.dart';

/// One kept copy: the allowed part of what the server sent, and when it was written.
typedef CachedPage = ({Map<String, dynamic> data, DateTime savedAt});

/// The names of the cached entries.
abstract final class CacheEntry {
  static const account = 'account';
  static const home = 'home';
  static const courses = 'courses';
  static const timetable = 'timetable';
  static String course(String cid) => '$_coursePrefix$cid';

  static const _coursePrefix = 'course.';
}

/// `GET /me/home`: what is open now, today's classes and study progress are never shown from a copy.
const _homeKeys = {'server_now', 'todo', 'announcements', 'unread_count', 'course_unread', 'friend_requests', 'has_unread'};

/// The rows of Home and of the course list: the keys their `fromJson` reads, so a field a row gains later stays out.
const _todoKeys = {'kind', 'course_id', 'course_title', 'assignment_id', 'title', 'due_at', 'submitted_count', 'roster_count'};
const _announcementKeys = {'course_id', 'course_title', 'id', 'title', 'published_at', 'is_read'};
const _summaryKeys = {
  'id',
  'title',
  'semester',
  'role',
  'created_at',
  'visible_to_students',
  'meetings',
  'periods',
  'archived_at',
  'owner_name',
  'is_sample',
  'starts_at',
  'ends_at',
  'region',
  'date_mode',
};

/// The friends list that may come with the timetable is not kept.
const _timetableKeys = {'entries', 'has_history'};

/// Without the socket ticket, today's exams, the viewer's roster row and the join code, which admits people.
const _courseKeys = {
  ..._summaryKeys,
  'description',
  'rev',
  'student_history_enabled',
  'student_count',
  'is_primary',
  'school_managed',
  'badges',
};

/// Without `exam_session`: an exam-only session never uses the cache.
const _accountKeys = {
  'id',
  'role',
  'display_name',
  'email',
  'email_verified',
  'locale',
  'default_student_no',
  'notify_prefs',
  'periods',
  'school',
  'has_password',
  'google_linked',
  'attendance_show_on_home',
  'attendance_defaults',
  'username',
  'avatar_url',
  'timetable_visibility',
  'friend_requests_open',
  'dismissed_hints',
  'terms',
  'teacher_application',
};

Map<String, dynamic> _only(Map<String, dynamic> json, Set<String> keys) => {
  for (final e in json.entries)
    if (keys.contains(e.key)) e.key: e.value,
};

List<Map<String, dynamic>> _rows(Object? raw, Set<String> keys) => [
  if (raw is List)
    for (final r in raw)
      if (r is Map) _only(Map<String, dynamic>.from(r), keys),
];

/// The part of a server answer that may be stored under [entry]: a list of allowed fields, so a field the API adds later
/// stays out until someone decides otherwise. An unknown entry keeps nothing.
Map<String, dynamic> cacheable(String entry, Map<String, dynamic> json) {
  switch (entry) {
    case CacheEntry.account:
      return _only(json, _accountKeys);
    case CacheEntry.home:
      final home = _only(json, _homeKeys);
      if (home.containsKey('todo')) home['todo'] = _rows(home['todo'], _todoKeys);
      if (home.containsKey('announcements')) home['announcements'] = _rows(home['announcements'], _announcementKeys);
      return home;
    case CacheEntry.courses:
      return {if (json.containsKey('results')) 'results': _rows(json['results'], _summaryKeys)};
    case CacheEntry.timetable:
      return _only(json, _timetableKeys);
    default:
      return entry.startsWith(CacheEntry._coursePrefix) ? _only(json, _courseKeys) : {};
  }
}

/// A page older than this is read again when the person returns to the App.
const pageResumeMaxAge = Duration(minutes: 5);

/// Whether a return to the App may read anything: not for a signed-out person, a session for one exam alone, or the demo.
bool mayRefreshOnReturn(AuthState auth) => !Env.demo && auth is SignedIn && auth.examSession == null;

/// When one page was last read from the server in this run, so a return to the App reads it again only once it is old. In memory
/// only: a copy on this device says nothing about it, and there is none when the cache is off or the entry too large.
class PageFreshness<T> {
  /// Null until a read succeeds, and again after one fails.
  DateTime? _readAt;

  /// What the last read came to, the value or the error, to give again.
  Future<T> Function()? _last;
  bool _started = false;
  bool _reading = false;
  bool _returned = false;

  /// Whether a return at [now] is to read the page again; true marks the next [read] as that one. Never for a page nothing has
  /// read, nor while a read is under way.
  bool takeReturn(DateTime now) {
    if (!_started || _reading) return false;
    if (_readAt case final at?) {
      final age = now.difference(at);
      // Negative: the clock was set back, so the age is not known.
      if (!age.isNegative && age <= pageResumeMaxAge) return false;
    }
    return _returned = true;
  }

  /// Runs [fetch], the provider's read begun at [at]. A read a return asked for that fails ends as the one before it did, value or
  /// error, when [keeps] says so: what is on screen stays, and the next return tries again. A read a newer one overtook records
  /// nothing.
  Future<T> read(Ref ref, DateTime at, Future<T> Function() fetch, {bool Function(Object error)? keeps}) async {
    final returned = _returned;
    _returned = false;
    _started = true;
    _reading = true;
    try {
      final value = await fetch();
      if (ref.mounted) {
        _reading = false;
        _readAt = at;
        _last = () => Future.value(value);
      }
      return value;
    } on Object catch (e, stack) {
      if (!ref.mounted) rethrow;
      _reading = false;
      _readAt = null;
      if (_last case final last? when returned && (keeps?.call(e) ?? false)) return last();
      _last = () => Future.error(e, stack);
      rethrow;
    }
  }
}

/// The last known pages of one user, so the app can open on them: in memory, which pages read while building, and in
/// [LocalStore]'s session scope, so every way out of a session removes them.
///
/// Best effort like the storage under it: nothing here throws. Memory changes at once; storage follows, one operation at
/// a time, so the last call wins in both.
class PageCache {
  PageCache(this._store, this._clock, {this.enabled = true});

  /// How long a copy may be shown.
  static const maxAge = Duration(days: 14);
  static const maxCourses = 12;

  /// Per entry, as stored: a browser's storage is shared with exam drafts and unsent answers.
  static const maxBytes = 256 * 1024;

  /// All stored entries together.
  static const maxTotalBytes = 1024 * 1024;

  /// A start does not wait longer than this for storage: it goes on as if there were no copy.
  static const loadLimit = Duration(seconds: 1);

  static const _prefix = 'page_cache.';
  static final _savedAt = RegExp(r'^\{"at":(-?\d+),');

  /// Whose copy is stored: the account JSON has no user id outside itself, and the start needs one to find it.
  static const _owner = StoreKey.session('${_prefix}owner');

  final LocalStore _store;
  final DateTime Function() _clock;

  /// False: nothing is read or written (the demo, and wherever an exam is taken). [remove] and [clear] still work.
  final bool enabled;

  String? _userId;
  final _pages = <String, CachedPage>{};

  /// Set by [clear]: an answer still on its way must not bring the signed-out user's pages back.
  bool _signedOut = false;

  /// Counts [clear], which overtakes every write and load that was asked for before it.
  int _generation = 0;

  /// Counts writes and removals, so a load does not put an older stored copy over a newer call.
  int _changes = 0;
  final _changedAt = <String, int>{};

  Future<void>? _storage;

  static StoreKey _key(String userId, String entry) => StoreKey.session('$_prefix$userId.$entry');

  /// Loads the copies of whoever's account was written last and returns their id; null when there is none.
  Future<String?> loadOwner() async {
    if (!enabled) return null;
    final generation = _generation;
    final before = _userId;
    var gaveUp = false;
    // An answer this late must not take the cache from whoever has it by now.
    bool stale() => gaveUp || generation != _generation;
    Future<String?> run() async {
      await _storage;
      final owner = await _store.getString(_owner);
      if (owner == null || stale() || _userId != before) return null;
      await _load(owner, abandoned: () => gaveUp);
      return stale() || _userId != owner ? null : owner;
    }

    try {
      return await run().timeout(
        loadLimit,
        onTimeout: () {
          gaveUp = true;
          return null;
        },
      );
    } on Object {
      return null;
    }
  }

  /// Makes [userId] the user of this cache and reads their stored copies into memory. The only way to take over from
  /// another user or after [clear]: the memory of a user before is dropped, and whatever is stored for anyone else goes.
  Future<void> load(String userId) => _load(userId);

  /// [abandoned]: the caller stopped waiting, so nothing more is put into memory.
  Future<void> _load(String userId, {bool Function()? abandoned}) async {
    if (!enabled) return;
    _switchTo(userId);
    unawaited(_queue(() => _removeOthers(userId)));
    final generation = _generation;
    final since = _changes;
    var gaveUp = false;
    bool stale() => gaveUp || generation != _generation || userId != _userId || (abandoned?.call() ?? false);
    Future<void> run() async {
      await _storage;
      final head = '$_prefix$userId.';
      for (final name in await _store.names(LocalScope.session, head)) {
        final entry = name.substring(head.length);
        final text = await _store.getString(_key(userId, entry));
        if (stale()) return;
        if (text == null || (_changedAt[entry] ?? 0) > since) continue;
        final page = _decode(text);
        if (page == null || _expired(page)) {
          unawaited(_queue(() => _store.remove(_key(userId, entry))));
        } else {
          _pages[entry] = page;
        }
      }
    }

    try {
      await run().timeout(loadLimit, onTimeout: () => gaveUp = true);
    } on Object {
      // No copy, then.
    }
  }

  /// The copy of [entry], from memory; null when there is none, it is too old, or [userId] is not the loaded user.
  CachedPage? read(String userId, String entry) {
    if (!enabled || userId != _userId) return null;
    final page = _pages[entry];
    if (page == null || !_expired(page)) return page;
    unawaited(remove(userId, entry));
    return null;
  }

  /// Keeps the allowed part of [data] as the copy of [entry].
  ///
  /// A write for another user than the loaded one, or after [clear], is dropped: it is an answer that came too late.
  /// Only a cache that was never loaded or cleared takes the user of its first write.
  Future<void> write(String userId, String entry, Map<String, dynamic> data) {
    if (!enabled) return Future.value();
    if (_userId == null && !_signedOut) _switchTo(userId);
    if (userId != _userId) return Future.value();

    final savedAt = _clock();
    String? text;
    CachedPage? page;
    try {
      final kept = cacheable(entry, data);
      if (kept.isNotEmpty) {
        final encoded = jsonEncode({'at': savedAt.millisecondsSinceEpoch, 'data': kept});
        if (utf8.encode(encoded).length <= maxBytes) {
          text = encoded;
          // From the text: the same shape as after a restart, and the caller's maps stay theirs.
          page = _decode(encoded);
        }
      }
    } on Object {
      // Not something that can be stored: the older copy goes, below.
    }

    _changed(entry);
    // Taken out first, so that among equal times the one just written is the newest.
    _pages.remove(entry);
    if (page != null) _pages[entry] = page;

    final generation = _generation;
    final since = _changes;
    final key = _key(userId, entry);
    return _queue(() async {
      if (generation != _generation) return;
      if (entry == CacheEntry.account) await _store.setString(_owner, userId);
      // A refused write leaves the older text, which a restart would bring back.
      if (text == null || !await _store.setString(key, text)) await _store.remove(key);
      await _trim(userId, written: entry, since: since);
    });
  }

  Future<void> remove(String userId, String entry) {
    if (userId == _userId) {
      _changed(entry);
      _pages.remove(entry);
    }
    return _queue(() => _store.remove(_key(userId, entry)));
  }

  /// Sign-out: every copy goes, from memory at once.
  Future<void> clear() {
    _generation++;
    _signedOut = true;
    _userId = null;
    _pages.clear();
    return _queue(() => _store.clearPrefix(LocalScope.session, _prefix));
  }

  void _switchTo(String userId) {
    _signedOut = false;
    if (userId == _userId) return;
    _userId = userId;
    _pages.clear();
  }

  void _changed(String entry) => _changedAt[entry] = ++_changes;

  Future<void> _removeOthers(String userId) async {
    for (final name in await _store.names(LocalScope.session, _prefix)) {
      final key = StoreKey.session(name);
      if (key.physical == _owner.physical) {
        if (await _store.getString(key) != userId) await _store.remove(key);
      } else if (!name.startsWith('$_prefix$userId.')) {
        await _store.remove(key);
      }
    }
  }

  /// Holds [userId]'s stored entries to [maxCourses] and [maxTotalBytes], dropping the courses saved longest ago. Read
  /// from storage, so that entries no load brought into memory count too. [written] goes last among equals; a course
  /// written again after [since] stays in memory, and its own write follows.
  Future<void> _trim(String userId, {required String written, required int since}) async {
    final head = '$_prefix$userId.';
    final courses = <({String entry, int at, int bytes})>[];
    var total = 0;
    for (final name in await _store.names(LocalScope.session, head)) {
      final text = await _store.getString(StoreKey.session(name));
      if (text == null) continue;
      final bytes = utf8.encode(text).length;
      total += bytes;
      final entry = name.substring(head.length);
      if (!entry.startsWith(CacheEntry._coursePrefix)) continue;
      // The time leads the stored text, so the rest need not be decoded.
      courses.add((entry: entry, at: int.tryParse(_savedAt.firstMatch(text)?.group(1) ?? '') ?? 0, bytes: bytes));
    }
    courses.sort((a, b) {
      if (a.entry == written || b.entry == written) return a.entry == written ? 1 : -1;
      return a.at.compareTo(b.at);
    });
    var count = courses.length;
    for (final course in courses) {
      if (count <= maxCourses && total <= maxTotalBytes) break;
      await _store.remove(_key(userId, course.entry));
      count--;
      total -= course.bytes;
      if (userId == _userId && (_changedAt[course.entry] ?? 0) <= since) {
        _changed(course.entry);
        _pages.remove(course.entry);
      }
    }
  }

  /// A time in the future (the clock was set back) says nothing about the age: too old.
  bool _expired(CachedPage page) {
    final age = _clock().difference(page.savedAt);
    return age.isNegative || age > maxAge;
  }

  static CachedPage? _decode(String text) {
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      return (data: json['data'] as Map<String, dynamic>, savedAt: DateTime.fromMillisecondsSinceEpoch(json['at'] as int));
    } on Object {
      return null;
    }
  }

  Future<void> _queue(Future<void> Function() operation) =>
      _storage = (_storage ?? Future<void>.value()).then((_) => operation()).catchError((Object _) {});
}

/// Off inside an exam browser and when the App was opened with an exam sign-in code: an exam is for whoever that says, never
/// for whoever was here last, and leaves nothing behind.
final pageCacheProvider = Provider<PageCache>(
  (ref) => PageCache(
    ref.watch(localStoreProvider),
    ref.watch(clockProvider),
    enabled: !ref.watch(examBrowserProvider) && ref.watch(examLoginCodeProvider) == null,
  ),
);
