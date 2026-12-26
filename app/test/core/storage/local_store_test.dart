import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages — the storage itself, as another tab writes it.
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:unicou_app/core/storage/local_store.dart';

void main() {
  const store = LocalStore();

  Future<Set<String>> keys() async => (await SharedPreferences.getInstance()).getKeys();

  test('keys are namespaced, versioned and scoped', () {
    expect(const StoreKey.global('a').physical, 'uc.v1.g.a');
    expect(const StoreKey.session('a', version: 2).physical, 'uc.v2.s.a');
    expect(const StoreKey.user('u1', 'a').physical, 'uc.v1.u.u1.a');
  });

  test('read-through: a legacy value is returned, moved to the new key, and the legacy key goes', () async {
    SharedPreferences.setMockInitialValues({'old_key': 'v', 'old_flag': true});
    expect(await store.getString(const StoreKey.global('a', legacy: ['old_key'])), 'v');
    expect(await store.getBool(const StoreKey.global('f', legacy: ['old_flag'])), isTrue);
    expect(await keys(), {'uc.v1.g.a', 'uc.v1.g.f'});
  });

  test('the new key wins over a legacy one, which is dropped', () async {
    SharedPreferences.setMockInitialValues({'uc.v1.g.a': 'new', 'old_key': 'old'});
    expect(await store.getString(const StoreKey.global('a', legacy: ['old_key'])), 'new');
    expect(await keys(), {'uc.v1.g.a'});
  });

  test('set and remove clear the legacy keys too', () async {
    SharedPreferences.setMockInitialValues({'old_key': 'old'});
    const k = StoreKey.global('a', legacy: ['old_key']);
    expect(await store.setString(k, 'x'), isTrue);
    expect(await keys(), {'uc.v1.g.a'});
    SharedPreferences.setMockInitialValues({'old_key': 'old', 'uc.v1.g.a': 'x'});
    await store.remove(k);
    expect(await keys(), isEmpty);
  });

  test('a fresh read sees what another browser tab stored since', () async {
    SharedPreferences.setMockInitialValues({});
    const k = StoreKey.global('f');
    expect(await store.getBool(k), isNull);
    await SharedPreferencesStorePlatform.instance.setValue('Bool', 'flutter.${k.physical}', true);
    expect(await store.getBool(k), isNull);
    expect(await store.getBool(k, fresh: true), isTrue);
  });

  test('names() adopts a legacy prefix and lists session names', () async {
    SharedPreferences.setMockInitialValues({'uc_outbox_q1': 'one', 'uc.v1.s.outbox.q2': 'two', 'other': 'x'});
    final names = await store.names(LocalScope.session, 'outbox.', legacyPrefix: 'uc_outbox_');
    expect(names..sort(), ['outbox.q1', 'outbox.q2']);
    expect(await store.getString(const StoreKey.session('outbox.q1')), 'one');
    expect(await keys(), {'uc.v1.s.outbox.q1', 'uc.v1.s.outbox.q2', 'other'});
  });

  group('clearing', () {
    Future<void> seed() async => SharedPreferences.setMockInitialValues({
      'uc.v1.g.device_id': 'd',
      'uc.v1.s.outbox.q1': 'o',
      'uc.v2.s.future': 'f',
      'uc.v1.u.u1.class_reminders': 'r1',
      'uc.v1.u.u2.class_reminders': 'r2',
      'uc_outbox_old': 'o',
      'uc_exam_monitor_q1': 'm',
      'uc.v1.g.exam_monitor.q2': 'm2',
      'course_copy:u1:c1': 'c',
      'uc_class_reminders:u1': 'r',
      'uc_exam_draft_u1_q1': 'draft',
      'uc_language': 'zh',
    });

    test('clearSession removes session-scoped data (any version, legacy too) and nothing else', () async {
      await seed();
      await store.clearSession();
      expect(await keys(), {
        'uc.v1.g.device_id',
        'uc.v1.g.exam_monitor.q2',
        'uc_exam_monitor_q1',
        'uc.v1.u.u1.class_reminders',
        'uc.v1.u.u2.class_reminders',
        'course_copy:u1:c1',
        'uc_class_reminders:u1',
        'uc_exam_draft_u1_q1',
        'uc_language',
      });
    });

    test('clearUser removes only that user\'s data', () async {
      await seed();
      await store.clearUser('u1');
      final left = await keys();
      expect(left, isNot(contains('uc.v1.u.u1.class_reminders')));
      expect(left, isNot(contains('course_copy:u1:c1')));
      expect(left, isNot(contains('uc_class_reminders:u1')));
      expect(left, contains('uc.v1.u.u2.class_reminders'));
      expect(left, contains('uc.v1.s.outbox.q1'));
    });

    test('clearAll removes everything this store namespaces, not the exam drafts or the language', () async {
      await seed();
      await store.clearAll();
      expect(await keys(), {'uc_exam_draft_u1_q1', 'uc_language'});
    });

    test('clearPrefix removes one family of values and leaves the rest of the scope', () async {
      SharedPreferences.setMockInitialValues({
        'uc.v1.s.outbox.q1': 'o',
        'uc_outbox_q2': 'o',
        'uc.v1.s.other': 'x',
        'uc.v1.g.outbox.q3': 'g',
      });
      await store.clearPrefix(LocalScope.session, 'outbox.', legacyPrefix: 'uc_outbox_');
      expect(await keys(), {'uc.v1.s.other', 'uc.v1.g.outbox.q3'});
    });
  });
}
