import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:unicou_app/features/activities/activity_models.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

Future<FakeApi> _staff(Map<String, dynamic> activity) => signedInApi({
  ...activityRoutes(list: [activityRow()], activity: activity),
  'PATCH /activities/q1/public': (o) async =>
      json({'public_enabled': bodyOf(o)['enabled'], 'public_code': bodyOf(o)['enabled'] == true ? 'ABC123' : null}),
  'GET /activities/q1/public': (o) async => json({'public_enabled': true, 'public_code': 'ABC123', 'guests': 3}),
});

Future<void> _open(WidgetTester tester, FakeApi api, String location, {bool anonymous = false}) async {
  await bootApp(tester, api, location: location, size: const Size(1280, 900), settle: false);
  await connectLive(tester, api, activities: [liveActivity(withKey: true, anonymous: anonymous)]);
}

Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 30));
}

void main() {
  testWidgets('guests are off until switched on; then the console shows the code and counts them apart', (tester) async {
    final api = await _staff(activityJson(status: 'open'));
    await _open(tester, api, '/courses/c1/live/q1');
    expect(_key('guest-share'), findsNothing);
    await tester.ensureVisible(_key('live-guests'));
    await tester.tap(_key('live-guests'));
    await pumpFrames(tester);
    expect(bodyOf(api.calls('PATCH', '/activities/q1/public').single), {'enabled': true});
    expect(_key('guest-share-code'), findsOneWidget);
    expect(find.text('訪客 3 人'), findsOneWidget);
    // Guests are not on the roster: the count stands alone.
    expect(tester.widget<Text>(_key('answered-count')).data, isNot(contains('/')));

    await tester.ensureVisible(_key('live-guests'));
    await tester.tap(_key('live-guests'));
    await pumpFrames(tester);
    expect(_key('guest-share'), findsNothing);
    expect(tester.widget<Text>(_key('answered-count')).data, contains('/'));
    await _leave(tester);
  });

  test('no roster is set against a count guests are in', () {
    final open = Activity.fromJson(activityJson(status: 'open'));
    final guests = Activity.fromJson({...activityJson(status: 'open'), 'public_code': 'ABC123'});
    expect(rosterBeside(open, 2, 3), 3);
    expect(rosterBeside(guests, 2, 3), isNull);
    // Switched off again, with their answers still in.
    expect(rosterBeside(open, 4, 3), isNull);
  });

  testWidgets('no switch where the question counts or cannot take guests', (tester) async {
    final exam = {...activityJson(status: 'open'), 'kind': 'exam'};
    await _open(tester, await _staff(exam), '/courses/c1/live/q1');
    expect(_key('live-guests'), findsNothing);
    await _leave(tester);
  });

  testWidgets('the projector shows address, code and QR only while guests are let in', (tester) async {
    final api = await _staff({...activityJson(status: 'open'), 'public_code': 'ABC123'});
    await _open(tester, api, '/courses/c1/live/q1/projector');
    await pumpFrames(tester);
    expect(_key('guest-projector-strip'), findsOneWidget);
    expect(find.text('ABC123'), findsOneWidget);
    expect(tester.widget<Text>(_key('projector-answered')).data, isNot(contains('/')));
    expect(_key('projector-qr'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _leave(tester);
  });

  testWidgets('the projector without guests has no strip', (tester) async {
    await _open(tester, await _staff(activityJson(status: 'open')), '/courses/c1/live/q1/projector');
    expect(_key('guest-projector-strip'), findsNothing);
    await _leave(tester);
  });
}
