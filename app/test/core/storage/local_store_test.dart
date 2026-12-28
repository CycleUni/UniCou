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
}
