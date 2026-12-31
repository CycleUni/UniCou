import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages — the storage itself, as another tab writes it.
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:unicou_app/core/storage/local_store.dart';

/// Storage whose reads can be made to fail or to take their time, as on a phone.
class _Storage extends InMemorySharedPreferencesStore {
  _Storage(super.data) : super.withData();
  bool broken = false;
  Completer<void>? reading;
  Completer<void>? writing;

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) async {
    if (broken) throw StateError('storage');
    final all = await super.getAllWithParameters(parameters);
    await reading?.future;
    return all;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    await writing?.future;
    return super.setValue(valueType, key, value);
  }
}

void main() {
  const store = LocalStore();

  Future<Set<String>> keys() async => (await SharedPreferences.getInstance()).getKeys();

  test('keys are namespaced, versioned and scoped', () {
    expect(const StoreKey.global('a').physical, 'uc.v1.g.a');
    expect(const StoreKey.session('a', version: 2).physical, 'uc.v2.s.a');
    expect(const StoreKey.user('u1', 'a').physical, 'uc.v1.u.u1.a');
  });

  test('a fresh read sees what another browser tab stored since', () async {
    SharedPreferences.setMockInitialValues({});
    const k = StoreKey.global('f');
    expect(await store.getBool(k), isNull);
    await SharedPreferencesStorePlatform.instance.setValue('Bool', 'flutter.${k.physical}', true);
    expect(await store.getBool(k), isNull);
    expect(await store.getBool(k, fresh: true), isTrue);
  });

  test('names() lists the names of one scope that start with the prefix', () async {
    SharedPreferences.setMockInitialValues({'uc.v1.s.outbox.q1': 'one', 'uc.v1.s.other': 'x', 'uc.v1.g.outbox.q2': 'g'});
    expect(await store.names(LocalScope.session, 'outbox.'), ['outbox.q1']);
  });

  group('clearing', () {
    Future<void> seed() async => SharedPreferences.setMockInitialValues({
      'uc.v1.g.device_id': 'd',
      'uc.v1.s.outbox.q1': 'o',
      'uc.v2.s.future': 'f',
      'uc.v1.u.u1.class_reminders': 'r1',
      'uc.v1.u.u2.class_reminders': 'r2',
      'uc.v1.g.exam_monitor.q2': 'm2',
      'uc_exam_draft_u1_q1': 'draft',
      'uc_language': 'zh',
    });

    test('clearSession removes session-scoped data (any version) and nothing else', () async {
      await seed();
      await store.clearSession();
      expect(await keys(), {
        'uc.v1.g.device_id',
        'uc.v1.g.exam_monitor.q2',
        'uc.v1.u.u1.class_reminders',
        'uc.v1.u.u2.class_reminders',
        'uc_exam_draft_u1_q1',
        'uc_language',
      });
    });

    test('clearUser removes only that user\'s data', () async {
      await seed();
      await store.clearUser('u1');
      final left = await keys();
      expect(left, isNot(contains('uc.v1.u.u1.class_reminders')));
      expect(left, contains('uc.v1.u.u2.class_reminders'));
      expect(left, contains('uc.v1.s.outbox.q1'));
    });

    test('clearAll removes everything this store namespaces, not the exam drafts or the language', () async {
      await seed();
      await store.clearAll();
      expect(await keys(), {'uc_exam_draft_u1_q1', 'uc_language'});
    });

    test('clearPrefix removes one family of values and leaves the rest of the scope', () async {
      SharedPreferences.setMockInitialValues({'uc.v1.s.outbox.q1': 'o', 'uc.v1.s.other': 'x', 'uc.v1.g.outbox.q3': 'g'});
      await store.clearPrefix(LocalScope.session, 'outbox.');
      expect(await keys(), {'uc.v1.s.other', 'uc.v1.g.outbox.q3'});
    });
  });

  group('beside another browser tab', () {
    const store = LocalStore(tabs: true);
    const mine = StoreKey.session('page.mine');
    const theirs = StoreKey.session('page.theirs');
    late _Storage storage;

    /// This tab has read the storage; then the other one writes to it.
    Future<void> open() async {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = storage = _Storage({'flutter.${mine.physical}': 'a'});
      expect(await store.getString(mine), 'a');
      await storage.setValue('String', 'flutter.${theirs.physical}', 'b');
    }

    Future<Set<String>> left() async => (await storage.getAll()).keys.toSet();

    test('names() lists what it wrote since, and its value can be read', () async {
      await open();
      expect(await store.names(LocalScope.session, 'page.'), unorderedEquals(['page.mine', 'page.theirs']));
      expect(await store.getString(theirs), 'b');
    });

    for (final (name, clear) in <(String, Future<void> Function())>[
      ('clearSession', store.clearSession),
      ('clearPrefix', () => store.clearPrefix(LocalScope.session, 'page.')),
      ('clearAll', store.clearAll),
    ]) {
      test('$name removes what it wrote since', () async {
        await open();
        await clear();
        expect(await left(), isEmpty);
      });
    }

    test('storage that cannot be read again: what is known goes all the same', () async {
      await open();
      storage.broken = true;
      expect(await store.names(LocalScope.session, 'page.'), ['page.mine']);
      await store.clearSession();
      storage.broken = false;
      expect(await left(), {'flutter.${theirs.physical}'});
    });

    test('a write begun before or during the reading is still there afterwards', () async {
      await open();
      storage.writing = Completer();
      storage.reading = Completer();
      final before = store.setString(const StoreKey.session('page.before'), '1');
      await pumpEventQueue();
      final names = store.names(LocalScope.session, 'page.');
      await pumpEventQueue();
      final during = store.setString(const StoreKey.session('page.during'), '2');
      final gone = store.remove(mine);
      await pumpEventQueue();
      storage.reading!.complete();
      await pumpEventQueue();
      storage.writing!.complete();
      expect(await names, unorderedEquals(['page.before', 'page.during', 'page.theirs']));
      await Future.wait([before, during, gone]);
      expect(await store.getString(const StoreKey.session('page.before')), '1');
      expect(await store.getString(const StoreKey.session('page.during')), '2');
      expect(await store.getString(mine), isNull);
      expect(await left(), hasLength(3));
    });
  });
}
