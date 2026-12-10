import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> _settings({String mode = 'required', bool tat = false, bool quitPassword = false}) => {
  'mode': mode,
  'verify': 'browser_exam_key',
  'bek': <String>[],
  'options': <String, Object?>{},
  'has_quit_password': quitPassword,
  'template': {'present': true},
  'config_key': 'c' * 64,
  'start_url': 'https://x.test/a',
  'take_a_test': {'mode': tat ? 'required' : 'off'},
  'take_a_test_url': 'ms-edu-secureassessment:x',
  'exempt': [
    {'user_id': 'u1', 'display_name': '小明'},
  ],
};

Future<FakeApi> _api(Map<String, Object?> settings, {List<Map<String, Object?>> events = const []}) => signedInApi({
  ...courseRoutes(),
  'GET /activities/a1/seb/settings': (o) async => json(settings),
  'GET /activities/a1/seb/events': (o) async => json({'results': events, 'next_cursor': null}),
});

void main() {
  const route = '/courses/c1/activities/a1/seb';

  testWidgets('SEB required: level, method, browser checks, SEB sections, actions, exemptions and events all show', (tester) async {
    final api = await _api(
      _settings(tat: true, quitPassword: true),
      events: [
        {'id': 'e1', 'user_id': 'u1', 'display_name': '小明', 'reason': 'seb.invalid', 'enforced': true, 'at': 1767225600000},
      ],
    );
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    for (final k in [
      'sec-level',
      'sec-method',
      'browser-tab',
      'seb-verify',
      'seb-config-key',
      'seb-bek',
      'seb-opt-allow-quit',
      'seb-hosts',
      'seb-quit-password',
      'seb-quit-clear',
      'seb-prohibited',
      'seb-permitted',
      'seb-template-present',
      'seb-template-upload',
      'seb-template-remove',
      'seb-template-as-is',
      'tat-enforce',
      'tat-link',
      'seb-save',
      'seb-config-download',
      'seb-exempt-u1',
      'seb-exempt-add',
      'seb-event-e1',
    ]) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(find.byKey(const ValueKey('seb-events-empty')), findsNothing);
  });

  testWidgets('Off: only the level, the save button and the exemption / event lists', (tester) async {
    final api = await _api(_settings(mode: 'off'));
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    expect(find.byKey(const ValueKey('sec-level')), findsOneWidget);
    expect(find.byKey(const ValueKey('sec-method')), findsNothing);
    expect(find.byKey(const ValueKey('browser-tab')), findsNothing);
    expect(find.byKey(const ValueKey('seb-verify')), findsNothing);
    expect(find.byKey(const ValueKey('tat-enforce')), findsNothing);
    expect(find.byKey(const ValueKey('seb-save')), findsOneWidget);
    expect(find.byKey(const ValueKey('seb-config-download')), findsNothing);
    expect(find.byKey(const ValueKey('seb-events-empty')), findsOneWidget);
  });
}
