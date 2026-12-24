import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/course_changed.dart';
import 'package:unicou_app/core/realtime/live_controller.dart';

import '../../../helpers/fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeApi api;
  late ProviderContainer c;
  late HintLedger ledger;

  Future<void> hint(String scope) async {
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': scope});
    await pumpEventQueue();
  }

  setUp(() async {
    api = await signedInApi(liveTicketRoutes());
    c = ProviderContainer(overrides: api.overrides());
    addTearDown(c.dispose);
    c.listen(liveProvider('c1'), (_, _) {});
    for (var i = 0; i < 50 && api.live.connections.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    api.live.last.open();
    await pumpEventQueue();
    ledger = HintLedger(c, 'c1');
  });

  test('a read covers the hints heard before it started, not those heard while it runs', () async {
    await hint('groups');
    expect(ledger.upToDate(['groups']), isFalse); // never read
    await ledger.during(() => hint('groups'));
    expect(ledger.covers('groups', 1), isTrue);
    expect(ledger.covers('groups', 2), isFalse);
    expect(ledger.upToDate(['groups']), isFalse);
    expect(ledger.upToDate(['roster']), isTrue); // no such hint at all
  });

  test('a failed read covers nothing', () async {
    await hint('groups');
    await expectLater(ledger.during<void>(() async => throw StateError('offline')), throwsStateError);
    expect(ledger.covers('groups', 1), isFalse);
  });

  test('another channel counts from zero: what was noted on the old one says nothing', () async {
    await hint('groups');
    await ledger.during(() async {});
    expect(ledger.covers('groups', 1), isTrue);
    final other = ProviderContainer(overrides: api.overrides());
    addTearDown(other.dispose);
    expect(HintLedger(other, 'c1').covers('groups', 1), isFalse);
  });

  test('a write under way during the read counts as one after it; tickets and read marks are no writes', () async {
    api.routes['POST /slow'] = (o) async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return json({});
    };
    api.routes['PUT /announcements/n1/read'] = (o) async => const FakeResponse(204);
    final slow = api.client.dio.post<Object?>('/slow');
    await pumpEventQueue();
    await ledger.during(() async {});
    final known = ledger.writesAtRead;
    await slow;
    expect(api.client.writes, greaterThan(known));
    final after = api.client.writes;
    await api.client.dio.put<Object?>('/announcements/n1/read');
    expect(api.client.writes, after);
  });
}
