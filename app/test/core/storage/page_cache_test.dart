import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages — the storage itself, as another tab writes it.
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/storage/local_store.dart';
import 'package:unicou_app/core/storage/page_cache.dart';

/// Storage that fails or hangs, which [LocalStore] itself never shows.
class _BadStore extends LocalStore {
  const _BadStore({this.hang = false});
  final bool hang;

  Future<T> _fail<T>() => hang ? Completer<T>().future : Future<T>.error(StateError('storage'));

  @override
  Future<String?> getString(StoreKey key) => _fail();
  @override
  Future<bool> setString(StoreKey key, String value) => _fail();
  @override
  Future<void> remove(StoreKey key) => _fail();
  @override
  Future<List<String>> names(LocalScope scope, String namePrefix, {String? userId, int version = 1}) => _fail();
  @override
  Future<void> clearPrefix(LocalScope scope, String namePrefix, {String? userId}) => _fail();
}

/// Storage that is late to say whose copy it holds.
class _SlowOwnerStore extends LocalStore {
  _SlowOwnerStore();
  final answer = Completer<void>();

  @override
  Future<String?> getString(StoreKey key) async {
    final value = await super.getString(key);
    if (key.name.endsWith('owner')) await answer.future;
    return value;
  }
}

/// Storage that names the owner after half a second and holds the entries back until told.
class _SlowEntriesStore extends LocalStore {
  _SlowEntriesStore();
  final answer = Completer<void>();

  @override
  Future<String?> getString(StoreKey key) async {
    final value = await super.getString(key);
    if (key.name.endsWith('owner')) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    } else {
      await answer.future;
    }
    return value;
  }
}

/// Storage with no room left for anything new.
class _FullStore extends LocalStore {
  const _FullStore();

  @override
  Future<bool> setString(StoreKey key, String value) async => false;
}

void main() {
  const store = LocalStore();
  late DateTime now;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = DateTime.utc(2026, 12, 31, 9);
  });

  PageCache cache({LocalStore backing = store, bool enabled = true}) => PageCache(backing, () => now, enabled: enabled);

  Future<PageCache> restarted([String userId = 'u1']) async {
    final c = cache();
    await c.load(userId);
    return c;
  }

  Future<Set<String>> keys() async => (await SharedPreferences.getInstance()).getKeys();
  String key(String entry, [String userId = 'u1']) => StoreKey.session('page_cache.$userId.$entry').physical;

  const home = {'server_now': 1, 'unread_count': 2};

  test('what was written is there after a restart', () async {
    final first = cache();
    await first.write('u1', CacheEntry.home, home);
    final page = (await restarted()).read('u1', CacheEntry.home)!;
    expect(page.data, home);
    expect(page.savedAt.isAtSameMomentAs(now), isTrue);
  });

  test('memory has a write at once, before storage does', () {
    final c = cache();
    final written = c.write('u1', CacheEntry.home, home);
    expect(c.read('u1', CacheEntry.home)!.data, home);
    return written;
  });

  group('only allowed fields are kept', () {
    test('home', () async {
      final c = cache();
      await c.write('u1', CacheEntry.home, {
        'server_now': 1,
        'live': [<String, dynamic>{}],
        'today': [<String, dynamic>{}],
        'study': <String, dynamic>{},
        'courses': <String, dynamic>{},
        'live_ticket': 't',
        'grades': <dynamic>[],
        'todo': [
          {'kind': 'submit', 'course_id': 'c', 'assignment_id': 'a', 'title': 't', 'score': 90},
        ],
        'announcements': [
          {'course_id': 'c', 'id': 'n', 'title': 't', 'is_read': false, 'live_ticket': 't'},
        ],
        'course_unread': {'c': 1},
        'friend_requests': 1,
        'has_unread': true,
      });
      expect(c.read('u1', CacheEntry.home)!.data, {
        'server_now': 1,
        'todo': [
          {'kind': 'submit', 'course_id': 'c', 'assignment_id': 'a', 'title': 't'},
        ],
        'announcements': [
          {'course_id': 'c', 'id': 'n', 'title': 't', 'is_read': false},
        ],
        'course_unread': {'c': 1},
        'friend_requests': 1,
        'has_unread': true,
      });
    });

    test('course list rows', () {
      expect(
        cacheable(CacheEntry.courses, {
          'results': [
            {'id': 'c', 'title': 'T', 'role': 'student', 'meetings': <dynamic>[], 'my_grade': 90, 'roster': <dynamic>[]},
          ],
          'next_cursor': 'x',
        }),
        {
          'results': [
            {'id': 'c', 'title': 'T', 'role': 'student', 'meetings': <dynamic>[]},
          ],
        },
      );
    });

    test('timetable drops the friends list', () {
      expect(cacheable(CacheEntry.timetable, {'entries': <dynamic>[], 'has_history': true, 'friends': <String, dynamic>{}}), {
        'entries': <dynamic>[],
        'has_history': true,
      });
    });

    test('course', () {
      expect(
        cacheable(CacheEntry.course('c'), {
          'id': 'c',
          'title': 'T',
          'role': 'student',
          'badges': {'announcements': 1},
          'live_ticket': 't',
          'join_code': 'ABC123',
          'join_code_enabled': true,
          'exams_today': <dynamic>[],
          'my_student_no': '1',
          'my_student_no_state': 'claimed',
          'roster': <dynamic>[],
        }),
        {
          'id': 'c',
          'title': 'T',
          'role': 'student',
          'badges': {'announcements': 1},
        },
      );
    });

    test('account', () {
      expect(
        cacheable(CacheEntry.account, {'id': 'u1', 'display_name': 'A', 'exam_session': <String, dynamic>{}, 'friends': <dynamic>[]}),
        {'id': 'u1', 'display_name': 'A'},
      );
    });

    test('an unknown entry keeps nothing', () async {
      expect(cacheable('grades', {'id': 'x'}), isEmpty);
      final c = cache();
      await c.write('u1', 'grades', {'id': 'x'});
      expect(c.read('u1', 'grades'), isNull);
      expect(await keys(), isEmpty);
    });
  });

  test('older than 14 days reads as null and is removed', () async {
    await cache().write('u1', CacheEntry.home, home);
    now = now.add(const Duration(days: 14));
    final c = await restarted();
    expect(c.read('u1', CacheEntry.home), isNotNull);
    now = now.add(const Duration(seconds: 1));
    expect(c.read('u1', CacheEntry.home), isNull);
    await pumpEventQueue();
    expect(await keys(), isNot(contains(key('home'))));
  });

  test('a copy from the future counts as too old', () async {
    await cache().write('u1', CacheEntry.home, home);
    now = now.subtract(const Duration(minutes: 1));
    expect((await restarted()).read('u1', CacheEntry.home), isNull);
    await pumpEventQueue();
    expect(await keys(), isNot(contains(key('home'))));
  });

  for (final (name, stored) in [
    ('malformed JSON', '{"at":'),
    ('a list', '[1]'),
    ('no time', '{"data":{}}'),
    ('data that is a list', '{"at":0,"data":[]}'),
  ]) {
    test('$name reads as null and is removed', () async {
      SharedPreferences.setMockInitialValues({key('home'): stored});
      expect((await restarted()).read('u1', CacheEntry.home), isNull);
      await pumpEventQueue();
      expect(await keys(), isEmpty);
    });
  }

  test('storage that throws reads as null, and nothing else throws', () async {
    final c = cache(backing: const _BadStore());
    expect(await c.loadOwner(), isNull);
    await c.load('u1');
    expect(c.read('u1', CacheEntry.home), isNull);
    await c.write('u1', CacheEntry.home, home);
    await c.remove('u1', CacheEntry.home);
    await c.clear();
  });

  testWidgets('storage that hangs is given up on', (tester) async {
    final c = cache(backing: const _BadStore(hang: true));
    var done = false;
    unawaited(c.loadOwner().then((id) => done = id == null));
    await tester.pump(PageCache.loadLimit);
    expect(done, isTrue);
    expect(c.read('u1', CacheEntry.home), isNull);
  });

  for (final (name, wait) in [('after it was given up on', PageCache.loadLimit), ('after another account was written', Duration.zero)]) {
    testWidgets('an owner that arrives $name does not take the cache over', (tester) async {
      await cache().write('u1', CacheEntry.account, {'id': 'u1'});
      final slow = _SlowOwnerStore();
      final c = cache(backing: slow);
      String? owner = 'pending';
      unawaited(c.loadOwner().then((id) => owner = id));
      await tester.pump(wait);
      unawaited(c.write('u2', CacheEntry.account, {'id': 'u2'}));
      slow.answer.complete();
      await tester.pumpAndSettle();
      expect(owner, isNull);
      expect(c.read('u2', CacheEntry.account), isNotNull);
    });
  }

  test('a write that storage refuses does not leave the older copy behind', () async {
    await cache().write('u1', CacheEntry.home, home);
    final c = cache(backing: const _FullStore());
    await c.load('u1');
    await c.write('u1', CacheEntry.home, {'server_now': 5});
    expect(c.read('u1', CacheEntry.home)!.data, {'server_now': 5});
    expect(await keys(), isEmpty);
  });

  test('data that cannot be encoded is not kept, and the older copy goes', () async {
    final c = cache();
    await c.write('u1', CacheEntry.home, home);
    await c.write('u1', CacheEntry.home, {'server_now': Object()});
    expect(c.read('u1', CacheEntry.home), isNull);
    expect(await keys(), isEmpty);
  });

  test('the 13th course drops the one saved longest ago', () async {
    final c = cache();
    await c.write('u1', CacheEntry.home, home);
    for (var i = 0; i < 13; i++) {
      now = now.add(const Duration(minutes: 1));
      await c.write('u1', CacheEntry.course('c$i'), {'id': 'c$i'});
    }
    for (final read in [c, await restarted()]) {
      expect(read.read('u1', CacheEntry.course('c0')), isNull);
      expect(read.read('u1', CacheEntry.course('c1')), isNotNull);
      expect(read.read('u1', CacheEntry.course('c12')), isNotNull);
      expect(read.read('u1', CacheEntry.home), isNotNull);
    }
    expect((await keys()).where((k) => k.contains('.course.')), hasLength(12));
  });

  test('the 13th course drops the oldest stored one, though it was never loaded', () async {
    final first = cache();
    for (var i = 0; i < 12; i++) {
      now = now.add(const Duration(minutes: 1));
      await first.write('u1', CacheEntry.course('c$i'), {'id': 'c$i'});
    }
    now = now.add(const Duration(minutes: 1));
    await cache().write('u1', CacheEntry.course('c12'), {'id': 'c12'});
    final stored = await keys();
    expect(stored, hasLength(12));
    expect(stored, isNot(contains(key('course.c0'))));
    expect(stored, contains(key('course.c12')));
  });

  test('all entries together stay within 1 MB: the courses saved longest ago go', () async {
    final big = 'x' * (200 * 1024);
    final c = cache();
    await c.write('u1', CacheEntry.home, {
      'todo': [
        {'title': big},
      ],
    });
    for (var i = 0; i < 6; i++) {
      now = now.add(const Duration(minutes: 1));
      await c.write('u1', CacheEntry.course('c$i'), {'title': big});
    }
    final prefs = await SharedPreferences.getInstance();
    final total = prefs.getKeys().fold<int>(0, (sum, k) => sum + prefs.getString(k)!.length);
    expect(total, lessThanOrEqualTo(PageCache.maxTotalBytes));
    for (final read in [c, await restarted()]) {
      expect(read.read('u1', CacheEntry.home), isNotNull);
      expect([for (var i = 0; i < 6; i++) read.read('u1', CacheEntry.course('c$i')) != null], [false, false, true, true, true, true]);
    }
  });

  testWidgets('a load that loadOwner gave up on fills nothing afterwards', (tester) async {
    await cache().write('u1', CacheEntry.account, {'id': 'u1'});
    final slow = _SlowEntriesStore();
    final c = cache(backing: slow);
    String? owner = 'pending';
    unawaited(c.loadOwner().then((id) => owner = id));
    // Half a second for the owner, then the entries are still out when loadOwner gives up.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(PageCache.loadLimit - const Duration(milliseconds: 500));
    expect(owner, isNull);
    slow.answer.complete();
    await tester.pumpAndSettle();
    expect(c.read('u1', CacheEntry.account), isNull);
  });

  test('an entry over 256 KB is not kept, and the older copy of it goes', () async {
    final c = cache();
    await c.write('u1', CacheEntry.account, {'id': 'u1'});
    await c.write('u1', CacheEntry.home, home);
    // Bytes, not characters: these are three each.
    await c.write('u1', CacheEntry.home, {
      'todo': [
        {'title': '課' * (90 * 1024)},
      ],
    });
    expect(c.read('u1', CacheEntry.home), isNull);
    expect(await keys(), isNot(contains(key('home'))));
    expect(c.read('u1', CacheEntry.account), isNotNull);
  });

  test('another user reads nothing', () async {
    final c = cache();
    await c.write('u1', CacheEntry.home, home);
    expect(c.read('u2', CacheEntry.home), isNull);
    await c.load('u2');
    expect(c.read('u1', CacheEntry.home), isNull);
    expect(c.read('u2', CacheEntry.home), isNull);
  });

  test('a late answer for the user before is not kept', () async {
    final c = cache();
    await c.load('u2');
    await c.write('u1', CacheEntry.home, home);
    expect(c.read('u1', CacheEntry.home), isNull);
    expect(await keys(), isEmpty);
  });

  test('loadOwner loads the account written last', () async {
    await cache().write('u1', CacheEntry.account, {'id': 'u1'});
    final c = cache();
    expect(await c.loadOwner(), 'u1');
    expect(c.read('u1', CacheEntry.account)!.data, {'id': 'u1'});
  });

  test('loadOwner is null when no account was written', () async {
    await cache().write('u1', CacheEntry.home, home);
    expect(await cache().loadOwner(), isNull);
  });

  test('only load takes the cache over from another user, who goes from storage', () async {
    final c = cache();
    await c.write('u1', CacheEntry.home, home);
    await c.write('u2', CacheEntry.account, {'id': 'u2'});
    expect(c.read('u1', CacheEntry.home), isNotNull);
    expect(c.read('u2', CacheEntry.account), isNull);
    await c.load('u2');
    await c.write('u2', CacheEntry.account, {'id': 'u2'});
    expect(c.read('u1', CacheEntry.home), isNull);
    expect(c.read('u2', CacheEntry.account), isNotNull);
    expect(await keys(), {key('account', 'u2'), const StoreKey.session('page_cache.owner').physical});
    expect(await cache().loadOwner(), 'u2');
  });

  test('a late account write of the user before changes nothing', () async {
    final c = cache();
    await c.load('u2');
    await c.write('u2', CacheEntry.account, {'id': 'u2'});
    await c.write('u1', CacheEntry.account, {'id': 'u1'});
    expect(c.read('u2', CacheEntry.account)!.data, {'id': 'u2'});
    expect(c.read('u1', CacheEntry.account), isNull);
    expect(await keys(), isNot(contains(key('account'))));
    expect(await cache().loadOwner(), 'u2');
  });

  test('a late account write after clear() stores nothing', () async {
    final c = cache();
    await c.write('u1', CacheEntry.account, {'id': 'u1'});
    await c.clear();
    await c.write('u1', CacheEntry.account, {'id': 'u1'});
    expect(c.read('u1', CacheEntry.account), isNull);
    expect(await keys(), isEmpty);
  });

  test('load removes what is stored for anyone else, and nothing else', () async {
    final first = cache();
    await first.write('u1', CacheEntry.account, {'id': 'u1'});
    await first.write('u1', CacheEntry.home, home);
    const outbox = StoreKey.session('outbox.q1');
    await store.setString(outbox, 'o');
    await store.setString(const StoreKey.session('page_cache.u2.home'), '{"at":${now.millisecondsSinceEpoch},"data":{"server_now":3}}');
    final c = await restarted('u2');
    expect(c.read('u2', CacheEntry.home)!.data, {'server_now': 3});
    await pumpEventQueue();
    expect(await keys(), {key('home', 'u2'), outbox.physical});
  });

  test('load of the owner keeps the owner', () async {
    await cache().write('u1', CacheEntry.account, {'id': 'u1'});
    await restarted();
    await pumpEventQueue();
    expect(await cache().loadOwner(), 'u1');
  });

  test('remove takes it from memory and storage', () async {
    final c = cache();
    await c.write('u1', CacheEntry.home, home);
    final removed = c.remove('u1', CacheEntry.home);
    expect(c.read('u1', CacheEntry.home), isNull);
    await removed;
    expect(await keys(), isEmpty);
  });

  test('concurrent writes of one entry end with the last one in both', () async {
    final c = cache();
    await Future.wait([
      for (var i = 0; i < 5; i++) c.write('u1', CacheEntry.home, {'server_now': i}),
    ]);
    expect(c.read('u1', CacheEntry.home)!.data, {'server_now': 4});
    expect((await restarted()).read('u1', CacheEntry.home)!.data, {'server_now': 4});
  });

  test('a write while loading is not replaced by the older stored copy', () async {
    await cache().write('u1', CacheEntry.home, home);
    final c = cache();
    final loading = c.load('u1');
    final writing = c.write('u1', CacheEntry.home, {'server_now': 9});
    await Future.wait([loading, writing]);
    expect(c.read('u1', CacheEntry.home)!.data, {'server_now': 9});
  });

  test('clear() during a write leaves nothing in memory or storage', () async {
    final c = cache();
    final writing = c.write('u1', CacheEntry.account, {'id': 'u1'});
    final clearing = c.clear();
    await Future.wait<void>([writing, clearing]);
    expect(c.read('u1', CacheEntry.account), isNull);
    expect(await keys(), isEmpty);
  });

  test('clear() during a load leaves nothing in memory', () async {
    await cache().write('u1', CacheEntry.home, home);
    final c = cache();
    final loading = c.load('u1');
    await Future.wait<void>([loading, c.clear()]);
    expect(c.read('u1', CacheEntry.home), isNull);
  });

  test('an answer that arrives after clear() is not kept, until the user is loaded again', () async {
    final c = cache();
    await c.write('u1', CacheEntry.home, home);
    await c.clear();
    await c.write('u1', CacheEntry.home, home);
    expect(c.read('u1', CacheEntry.home), isNull);
    expect(await keys(), isEmpty);
    await c.load('u1');
    await c.write('u1', CacheEntry.home, home);
    expect(c.read('u1', CacheEntry.home), isNotNull);
  });

  test('a disabled cache reads and writes nothing, and still clears', () async {
    await cache().write('u1', CacheEntry.account, {'id': 'u1'});
    final off = cache(enabled: false);
    expect(await off.loadOwner(), isNull);
    await off.load('u1');
    expect(off.read('u1', CacheEntry.account), isNull);
    await off.write('u1', CacheEntry.home, home);
    expect(await keys(), isNot(contains(key('home'))));
    await off.clear();
    expect(await keys(), isEmpty);
  });

  test('LocalStore.clearSession removes every entry', () async {
    final c = cache();
    await c.write('u1', CacheEntry.account, {'id': 'u1'});
    await c.write('u1', CacheEntry.home, home);
    await store.clearSession();
    expect(await keys(), isEmpty);
  });

  test('the provider gives an enabled cache', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(pageCacheProvider).enabled, isTrue);
  });

  test('a return reads nothing for a signed-out person or an exam-only session', () {
    SignedIn account({ExamSession? exam}) => SignedIn(userId: 'u1', role: GlobalRole.student, displayName: 'S', examSession: exam);
    expect(mayRefreshOnReturn(const SignedOut()), isFalse);
    expect(mayRefreshOnReturn(account(exam: ExamSession.fromJson({'activity_id': 'a1', 'course_id': 'c1', 'ends_at': 1000}))), isFalse);
    expect(mayRefreshOnReturn(account()), isTrue);
  });

  test('courses another browser tab saved count towards the most that are kept', () async {
    SharedPreferences.setMockInitialValues({});
    var now = DateTime.utc(2026, 12, 1);
    final cache = PageCache(const LocalStore(tabs: true), () => now);
    await cache.write('u1', CacheEntry.course('mine'), {'id': 'mine'});
    final storage = SharedPreferencesStorePlatform.instance;
    for (var i = 0; i < PageCache.maxCourses; i++) {
      final at = now.add(Duration(minutes: i + 1)).millisecondsSinceEpoch;
      await storage.setValue('String', 'flutter.uc.v1.s.page_cache.u1.course.t$i', '{"at":$at,"data":{"id":"t$i"}}');
    }
    now = now.add(const Duration(hours: 1));
    await cache.write('u1', CacheEntry.course('new'), {'id': 'new'});
    final left = [
      for (final k in (await storage.getAll()).keys)
        if (k.contains('.course.')) k.split('.').last,
    ];
    expect(left, hasLength(PageCache.maxCourses));
    expect(left, contains('new'));
    expect(left, isNot(anyOf(contains('mine'), contains('t0'))));
    await cache.clear();
    expect(await storage.getAll(), isEmpty);
  });
}
