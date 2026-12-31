import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/env.dart';
import 'package:unicou_app/shared/ui/ui.dart';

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

// D33: verification, features and the optional extras fold into the advanced section.
Future<void> expandAdvanced(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('seb-advanced')));
  await tester.pumpAndSettle();
}

void main() {
  const route = '/courses/c1/activities/a1/seb';

  testWidgets('each section leads to its part of the help centre page, and keeps what the level cannot prevent', (tester) async {
    final api = await _api(_settings(tat: true, quitPassword: true));
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    await expandAdvanced(tester);
    expect(find.textContaining('無法完全防止作弊'), findsOneWidget);
    expect(find.textContaining('無法完全防止。'), findsOneWidget);
    for (final (key, anchor) in [
      ('sec-level-help', 'levels'),
      ('seb-monitor-help', 'monitoring'),
      ('seb-verify-help', 'verification'),
      ('sec-extra-help', 'extra'),
    ]) {
      await tester.tap(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(UButton)));
      expect(api.opened.last, ('${Env.aboutBase}/guide/teacher/exam-security?embed&theme=light#$anchor', '作答監控與考試防護'));
    }
  });

  testWidgets('SEB required: level, method, the monitor, SEB sections, actions, exemptions and events all show', (tester) async {
    final api = await _api(
      _settings(tat: true, quitPassword: true),
      events: [
        {'id': 'e1', 'user_id': 'u1', 'display_name': '小明', 'reason': 'seb.invalid', 'enforced': true, 'at': 1767225600000},
      ],
    );
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    await expandAdvanced(tester);
    for (final k in [
      'sec-level',
      'sec-method',
      'seb-monitor-fullscreen',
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
      'tat-always-locked',
      'tat-link',
      'seb-save',
      'seb-config-download',
      'seb-exempt-u1',
      'seb-exempt-add',
      'seb-event-e1',
      'sec-ip-allow',
      'seb-strict-nonce',
    ]) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(find.byKey(const ValueKey('seb-events-empty')), findsNothing);
  });

  testWidgets('the classroom network and the one-time nonce are saved; how each student got in is listed', (tester) async {
    Map<String, dynamic>? sent;
    final settings = {
      ..._settings(),
      'verify': 'config_key',
      'ip_allow': ['10.0.0.0/8'],
    };
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /activities/a1/seb/settings': (o) async => json(settings),
      'PUT /activities/a1/seb/settings': (o) async {
        sent = Map<String, dynamic>.from(o.data as Map);
        return json(settings);
      },
      'GET /activities/a1/seb/events': (o) async => json({
        'results': [
          {'id': 'e1', 'user_id': 'u1', 'display_name': '小明', 'reason': 'pass.config_key', 'enforced': false, 'at': 1767225600000},
          {'id': 'e2', 'user_id': 'u2', 'display_name': '小華', 'reason': 'seb.network', 'enforced': true, 'at': 1767225600000},
        ],
        'next_cursor': null,
      }),
    });
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    await expandAdvanced(tester);
    expect(find.textContaining('用 Config Key 進入'), findsOneWidget);
    expect(find.textContaining('不在考場網路範圍內'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('sec-ip-allow')), '10.0.0.0/8\n192.168.1.0/24');
    await tester.tap(find.byKey(const ValueKey('seb-strict-nonce')));
    await tester.tap(find.byKey(const ValueKey('seb-save')));
    await tester.pumpAndSettle();
    expect(sent?['ip_allow'], ['10.0.0.0/8', '192.168.1.0/24']);
    expect(sent?['strict_nonce'], isTrue);
  });

  testWidgets('one optional section holds the network, the nonce and the exam-room options', (tester) async {
    final api = await _api({..._settings(), 'verify': 'config_key'});
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    await expandAdvanced(tester);
    expect(find.text('考場與設定檔'), findsNothing);
    final section = find.ancestor(of: find.byKey(const ValueKey('sec-ip-allow')), matching: find.byKey(const ValueKey('sec-extra')));
    for (final k in ['sec-ip-allow', 'seb-strict-nonce', 'seb-open-book', 'seb-narrow-filter', 'seb-proctor-password']) {
      expect(
        find.descendant(of: section, matching: find.byKey(ValueKey(k))),
        findsOneWidget,
        reason: k,
      );
    }
  });

  testWidgets('while Take a Test also counts, the nonce cannot be switched on and says why', (tester) async {
    Map<String, dynamic>? sent;
    final settings = {..._settings(tat: true), 'verify': 'config_key', 'strict_nonce': true};
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /activities/a1/seb/settings': (o) async => json(settings),
      'PUT /activities/a1/seb/settings': (o) async {
        sent = Map<String, dynamic>.from(o.data as Map);
        return json(settings);
      },
      'GET /activities/a1/seb/events': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    await expandAdvanced(tester);
    expect(find.byKey(const ValueKey('seb-strict-nonce-tat')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('seb-save')));
    await tester.pumpAndSettle();
    expect(sent?['strict_nonce'], isFalse);
  });

  testWidgets('a template used as it is whose start URL is not the exam page gets a warning', (tester) async {
    Map<String, Object?> withStart(String start) => {
      ..._settings(),
      'verify': 'config_key',
      'options': {'use_template_as_is': true},
      'template': {'present': true, 'start_url': start},
    };
    final api = await _api(withStart('https://x.test/'));
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    await expandAdvanced(tester);
    expect(find.byKey(const ValueKey('seb-template-start-warn')), findsOneWidget);
  });

  testWidgets('no warning when the template starts at the exam page', (tester) async {
    final api = await _api({
      ..._settings(),
      'verify': 'config_key',
      'options': {'use_template_as_is': true},
      'template': {'present': true, 'start_url': 'https://x.test/a'},
    });
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    await expandAdvanced(tester);
    expect(find.byKey(const ValueKey('seb-template-start-warn')), findsNothing);
  });

  testWidgets('Off: only the level, the save button and the exemption / event lists', (tester) async {
    final api = await _api(_settings(mode: 'off'));
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    expect(find.byKey(const ValueKey('sec-level')), findsOneWidget);
    expect(find.byKey(const ValueKey('sec-method')), findsNothing);
    expect(find.byKey(const ValueKey('seb-monitor-fullscreen')), findsNothing);
    expect(find.byKey(const ValueKey('seb-verify')), findsNothing);
    expect(find.byKey(const ValueKey('tat-always-locked')), findsNothing);
    expect(find.byKey(const ValueKey('seb-save')), findsOneWidget);
    expect(find.byKey(const ValueKey('seb-config-download')), findsNothing);
    expect(find.byKey(const ValueKey('seb-events-empty')), findsOneWidget);
  });

  for (final locked in [false, true]) {
    testWidgets(
      locked
          ? 'standard, once the exam is played: the monitor is shown fixed and not sent'
          : 'standard is the exam monitor: saved with its full screen',
      (tester) async {
        Map<String, dynamic>? sent;
        final settings = {
          ..._settings(mode: 'off'),
          // The server's default for an exam that never used SEB.
          'verify': 'config_key',
          'monitor': {'enabled': true, 'fullscreen': false, 'locked': locked},
        };
        final api = await signedInApi({
          ...courseRoutes(),
          'GET /activities/a1/seb/settings': (o) async => json(settings),
          'PUT /activities/a1/seb/settings': (o) async {
            sent = Map<String, dynamic>.from(o.data as Map);
            return json(settings);
          },
          'GET /activities/a1/seb/events': (o) async => json({'results': <Object>[], 'next_cursor': null}),
        });
        await bootApp(tester, api, location: route, size: const Size(900, 7000));
        expect(find.byKey(const ValueKey('seb-monitor-locked')), locked ? findsOneWidget : findsNothing);
        await tester.tap(find.byKey(const ValueKey('seb-monitor-fullscreen')));
        await tester.tap(find.byKey(const ValueKey('seb-save')));
        await tester.pumpAndSettle();
        expect(sent?['mode'], 'off');
        if (locked) {
          expect(sent, isNot(contains('monitor')));
        } else {
          expect(sent?['monitor'], {'enabled': true, 'fullscreen': true});
        }
      },
    );
  }
}
