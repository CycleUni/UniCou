import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:unicou_app/core/config/env.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/ui_finders.dart';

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

  setUp(() => SharedPreferences.setMockInitialValues({}));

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
          expect(sent?['monitor'], {'enabled': true, 'fullscreen': true, 'cover_on_blur': false, 'watermark': false});
        }
      },
    );
  }

  /// The page over a server that answers [settings] and keeps what is sent to it.
  Future<({FakeApi api, Map<String, List<Object?>> sent})> openPage(
    WidgetTester tester,
    Map<String, Object?> Function() settings, {
    FakeResponse? Function()? refuse,
    Duration? answerAfter,
    Size size = const Size(900, 7000),
  }) async {
    final sent = <String, List<Object?>>{};
    Future<FakeResponse> keep(String route, Object? body, Object answer) async {
      (sent[route] ??= []).add(body);
      if (answerAfter != null) await Future<void>.delayed(answerAfter);
      return refuse?.call() ?? json(answer);
    }

    final api = await signedInApi({
      ...courseRoutes(),
      'GET /activities/a1/seb/settings': (o) async => json(settings()),
      'PUT /activities/a1/seb/settings': (o) => keep('save', o.data, settings()),
      'PATCH /activities/a1/exam-limits': (o) => keep('limits', o.data, {'cover_on_blur': false}),
      'PUT /activities/a1/exam-students/u2': (o) => keep('u2', o.data, {'no_limits': true}),
      'PUT /activities/a1/seb/exempt/u2': (o) => keep('exempt', o.data, {'exempt': true}),
      'PUT /activities/a1/exam-students/u3': (o) => keep('u3', o.data, {'no_limits': false}),
      'GET /courses/c1/members': (o) async => json({
        'results': [
          for (final (id, name) in const [('u2', '小華'), ('u3', '小美')])
            {'user_id': id, 'display_name': name, 'course_role': 'student', 'status': 'active'},
        ],
        'next_cursor': null,
      }),
      'GET /activities/a1/seb/events': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    await bootApp(tester, api, location: route, size: size);
    return (api: api, sent: sent);
  }

  Map<String, Object?> withMonitor({
    String mode = 'off',
    bool enabled = true,
    bool cover = false,
    bool watermark = false,
    bool locked = false,
    bool canUncover = false,
  }) => {
    ..._settings(mode: mode),
    'verify': 'config_key',
    'monitor': {
      'enabled': enabled,
      'fullscreen': false,
      'cover_on_blur': cover,
      'watermark': watermark,
      'locked': locked,
      'can_uncover': canUncover,
    },
  };

  USwitchRow row(WidgetTester tester, String key) => tester.widget<USwitchRow>(find.byKey(ValueKey(key)));

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) => tap(tester, find.byKey(const ValueKey('seb-save')));

  for (final level in ['標準', '完整', '嚴格']) {
    testWidgets('picking $level turns the cover and the watermark on', (tester) async {
      final (api: _, :sent) = await openPage(tester, () => withMonitor(enabled: false));
      await tap(tester, find.descendant(of: find.byKey(const ValueKey('sec-level')), matching: find.text(level)));
      expect(row(tester, 'seb-monitor-cover').value, isTrue);
      expect(row(tester, 'seb-monitor-watermark').value, isTrue);
      await save(tester);
      expect((sent['save']!.single! as Map)['monitor'], containsPair('cover_on_blur', true));
      expect((sent['save']!.single! as Map)['monitor'], containsPair('watermark', true));
    });
  }

  testWidgets('a stored standard exam with both off shows and saves them off', (tester) async {
    final (api: _, :sent) = await openPage(tester, withMonitor);
    expect(row(tester, 'seb-monitor-cover').value, isFalse);
    expect(row(tester, 'seb-monitor-watermark').value, isFalse);
    await save(tester);
    expect((sent['save']!.single! as Map)['monitor'], {'enabled': true, 'fullscreen': false, 'cover_on_blur': false, 'watermark': false});
  });

  testWidgets('turning the level off names neither, so the server keeps what it stores', (tester) async {
    final (api: _, :sent) = await openPage(tester, () => withMonitor(cover: true, watermark: true));
    await tap(tester, find.descendant(of: find.byKey(const ValueKey('sec-level')), matching: find.text('關閉')));
    await save(tester);
    expect((sent['save']!.single! as Map)['monitor'], {'enabled': false, 'fullscreen': false});
  });

  testWidgets('open exam: the cover can only be turned off, asked first, at once, and is no unsaved edit', (tester) async {
    final (api: _, :sent) = await openPage(tester, () => withMonitor(cover: true, watermark: true, locked: true, canUncover: true));
    expect(row(tester, 'seb-monitor-watermark').onChanged, isNull);
    final cover = find.byKey(const ValueKey('seb-monitor-cover'));
    await tap(tester, cover);
    expect(find.text('關閉後，考試期間無法再開啟。'), findsOneWidget);
    await tap(tester, find.text('取消'));
    expect(sent['limits'], isNull);
    expect(row(tester, 'seb-monitor-cover').value, isTrue);
    await tap(tester, cover);
    expect(find.descendant(of: find.byKey(const ValueKey('confirm-ok')), matching: find.text('關閉')), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('confirm-ok')));
    expect(sent['limits'], [
      {'cover_on_blur': false},
    ]);
    expect(sent['save'], isNull);
    expect(row(tester, 'seb-monitor-cover').value, isFalse);
    expect(row(tester, 'seb-monitor-cover').onChanged, isNull);
    // Nothing unsaved: reading the saved copy again asks nothing.
    await tap(tester, find.byKey(const ValueKey('seb-reload')));
    expect(find.byType(UDialog), findsNothing);
  });

  // Flutter's flushSemantics throws when the page under the closing dialog changes its height while a button far below the
  // window is disabled: it reads an ancestor left from the flush before. Needs a real window size and an answer frames later.
  testWidgets('lifting the cover with the semantics on leaves the rest of the page as it is', (tester) async {
    final semantics = tester.ensureSemantics();
    final (api: _, :sent) = await openPage(
      tester,
      () => withMonitor(cover: true, watermark: true, locked: true, canUncover: true),
      answerAfter: const Duration(milliseconds: 100),
      size: const Size(1292, 840),
    );
    await tap(tester, find.byKey(const ValueKey('seb-monitor-cover')));
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    // On its way: not a second time, and nothing else is locked.
    expect(row(tester, 'seb-monitor-cover').value, isTrue);
    expect(row(tester, 'seb-monitor-cover').onChanged, isNull);
    expect(tester.widget<UButton>(find.byKey(const ValueKey('seb-save'))).onPressed, isNotNull);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(sent['limits'], hasLength(1));
    expect(row(tester, 'seb-monitor-cover').value, isFalse);
    semantics.dispose();
  });

  testWidgets('a refused lift leaves the cover on and says why; an unsaved edit survives a lift', (tester) async {
    var down = true;
    final (api: _, :sent) = await openPage(
      tester,
      () => withMonitor(mode: 'required', cover: true, locked: true, canUncover: true),
      refuse: () => down ? FakeResponse.error(503, 'common.errUnavailable') : null,
    );
    await expandAdvanced(tester);
    await tester.enterText(find.byKey(const ValueKey('sec-ip-allow')), '10.0.0.0/8');
    await tap(tester, find.byKey(const ValueKey('seb-monitor-cover')));
    await tap(tester, find.byKey(const ValueKey('confirm-ok')));
    expect(row(tester, 'seb-monitor-cover').value, isTrue);
    expect(row(tester, 'seb-monitor-cover').onChanged, isNotNull);
    expect(find.text('服務暫時無法使用，請稍後再試'), findsOneWidget);
    down = false;
    await tap(tester, find.byKey(const ValueKey('seb-monitor-cover')));
    await tap(tester, find.byKey(const ValueKey('confirm-ok')));
    expect(sent['limits'], hasLength(2));
    expect(row(tester, 'seb-monitor-cover').value, isFalse);
    expect(find.text('10.0.0.0/8'), findsOneWidget);
  });

  testWidgets('an exam that is over: cover and watermark are fixed', (tester) async {
    await openPage(tester, () => withMonitor(cover: true, watermark: true, locked: true));
    expect(row(tester, 'seb-monitor-cover').onChanged, isNull);
    expect(row(tester, 'seb-monitor-watermark').onChanged, isNull);
  });

  testWidgets('the exemption list says what it lifts, and what it does not where the other list shows', (tester) async {
    await openPage(tester, withMonitor);
    final lifts = find.text('名單內的學生不需使用 SEB 或 Take a Test 作答，例如補考，或無法安裝所需程式的學生。');
    final stays = find.text('全螢幕、遮住題目與浮水印仍適用；要解除，請加入「不受限制的學生」。');
    expect(lifts, findsOneWidget);
    expect(stays, findsOneWidget);
    // Off: no such limits and no such list.
    await tap(tester, find.descendant(of: find.byKey(const ValueKey('sec-level')), matching: find.text('關閉')));
    expect(lifts, findsOneWidget);
    expect(stays, findsNothing);
  });

  testWidgets('students without limits: listed for every level but Off, added with the picker and removed at once', (tester) async {
    var rules = [
      {'user_id': 'u3', 'display_name': '小美', 'no_limits': true},
    ];
    final (api: _, :sent) = await openPage(tester, () => {...withMonitor(), 'student_rules': rules});
    expect(find.text('不受限制的學生'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-no-limits-u3')), findsOneWidget);
    // Which student a remove button takes off is said (the exemption list's too).
    expect(byUTooltip('移除「小美」'), findsOneWidget);
    expect(byUTooltip('移除「小明」'), findsOneWidget);

    await tap(tester, find.byKey(const ValueKey('exam-no-limits-add')));
    // Already listed: not offered again.
    expect(find.byKey(const ValueKey('exam-no-limits-pick-u3')), findsNothing);
    rules = [
      ...rules,
      {'user_id': 'u2', 'display_name': '小華', 'no_limits': true},
    ];
    await tap(tester, find.byKey(const ValueKey('exam-no-limits-pick-u2')));
    expect(sent['u2'], [
      {'no_limits': true},
    ]);
    expect(find.byKey(const ValueKey('exam-no-limits-u2')), findsOneWidget);

    rules = [rules.last];
    await tap(tester, find.byKey(const ValueKey('exam-no-limits-remove-u3')));
    expect(sent['u3'], [
      {'no_limits': false},
    ]);
    expect(find.byKey(const ValueKey('exam-no-limits-u3')), findsNothing);
    expect(sent['save'], isNull);

    await tap(tester, find.descendant(of: find.byKey(const ValueKey('sec-level')), matching: find.text('關閉')));
    expect(find.text('不受限制的學生'), findsNothing);
  });

  testWidgets('a level over a monitor that is off starts both on, with nothing to save yet; a change then counts', (tester) async {
    final (api: _, :sent) = await openPage(tester, () => withMonitor(mode: 'required', enabled: false));
    expect(row(tester, 'seb-monitor-cover').value, isTrue);
    expect(row(tester, 'seb-monitor-watermark').value, isTrue);
    await tap(tester, find.byKey(const ValueKey('seb-reload')));
    expect(find.byType(UDialog), findsNothing);
    await save(tester);
    expect((sent['save']!.single! as Map)['monitor'], {'enabled': true, 'fullscreen': false, 'cover_on_blur': true, 'watermark': true});

    // The saved copy still says off (the fake server): turning one off is an edit.
    await tap(tester, find.byKey(const ValueKey('seb-monitor-cover')));
    await tap(tester, find.byKey(const ValueKey('seb-reload')));
    expect(find.byType(UDialog), findsOneWidget);
  });

  for (final level in ['standard', 'off']) {
    testWidgets('previous settings from before the two options, level $level', (tester) async {
      SharedPreferences.setMockInitialValues({
        'uc.v1.u.u1.seb_previous_settings': jsonEncode({
          'method': 'none',
          'level': level,
          'monitor': {'enabled': level != 'off', 'fullscreen': false},
        }),
      });
      final (api: _, :sent) = await openPage(tester, () => withMonitor(enabled: false));
      await tap(tester, find.byKey(const ValueKey('seb-apply-previous')));
      if (level == 'off') {
        await save(tester);
        expect((sent['save']!.single! as Map)['monitor'], {'enabled': false, 'fullscreen': false});
      } else {
        expect(row(tester, 'seb-monitor-cover').value, isTrue);
        expect(row(tester, 'seb-monitor-watermark').value, isTrue);
      }
    });
  }

  Finder level(String label) => find.descendant(of: find.byKey(const ValueKey('sec-level')), matching: find.text(label));

  Future<void> expectNothingUnsaved(WidgetTester tester) async {
    await tap(tester, find.byKey(const ValueKey('seb-reload')));
    expect(find.byType(UDialog), findsNothing);
  }

  testWidgets('tapping the level already selected leaves a stored off cover and watermark off', (tester) async {
    await openPage(tester, withMonitor);
    await tap(tester, level('標準'));
    expect(row(tester, 'seb-monitor-cover').value, isFalse);
    expect(row(tester, 'seb-monitor-watermark').value, isFalse);
    await expectNothingUnsaved(tester);
  });

  testWidgets('a level picked and then Off again is nothing to save', (tester) async {
    await openPage(tester, () => withMonitor(enabled: false));
    await tap(tester, level('標準'));
    await tap(tester, level('關閉'));
    await expectNothingUnsaved(tester);
  });

  for (final (list, add) in [('students without limits', 'exam-no-limits'), ('exemptions', 'seb-exempt')]) {
    for (final lifted in [false, true]) {
      testWidgets('the exam opened meanwhile, seen after a change of the $list: ${lifted ? 'lifted elsewhere' : 'lifted here'}', (
        tester,
      ) async {
        var settings = withMonitor(mode: 'required', cover: true, watermark: true);
        final (api: _, :sent) = await openPage(tester, () => settings);
        await expandAdvanced(tester);
        await tester.enterText(find.byKey(const ValueKey('sec-ip-allow')), '10.0.0.0/8');
        await tap(tester, find.byKey(ValueKey('$add-add')));
        settings = withMonitor(mode: 'required', cover: !lifted, watermark: true, locked: true, canUncover: !lifted);
        await tap(tester, find.byKey(ValueKey('$add-pick-u2')));
        expect(find.text('10.0.0.0/8'), findsOneWidget);
        expect(row(tester, 'seb-monitor-watermark').onChanged, isNull);
        if (!lifted) {
          await tap(tester, find.byKey(const ValueKey('seb-monitor-cover')));
          await tap(tester, find.byKey(const ValueKey('confirm-ok')));
          expect(sent['limits'], hasLength(1));
        }
        expect(row(tester, 'seb-monitor-cover').value, isFalse);
        // Only the typed range is unsaved: without it, nothing is.
        await tester.enterText(find.byKey(const ValueKey('sec-ip-allow')), '');
        await tester.pumpAndSettle();
        await expectNothingUnsaved(tester);
      });
    }
  }

  testWidgets('a roster that cannot be read is said when adding a student', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /activities/a1/seb/settings': (o) async => json(withMonitor()),
      'GET /activities/a1/seb/events': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      'GET /courses/c1/members': (o) async => FakeResponse.error(503, 'common.errUnavailable'),
    });
    await bootApp(tester, api, location: route, size: const Size(900, 7000));
    await tap(tester, find.byKey(const ValueKey('exam-no-limits-add')));
    expect(find.text('服務暫時無法使用，請稍後再試'), findsOneWidget);
  });

  testWidgets('the exam reset meanwhile, seen after a change of a list: the switches count and are sent again', (tester) async {
    var settings = withMonitor(locked: true);
    final (api: _, :sent) = await openPage(tester, () => settings);
    await tap(tester, find.byKey(const ValueKey('exam-no-limits-add')));
    settings = withMonitor();
    await tap(tester, find.byKey(const ValueKey('exam-no-limits-pick-u2')));
    // No reload here: that would read the whole monitor anew.
    await tap(tester, find.byKey(const ValueKey('seb-monitor-cover')));
    await tap(tester, find.byKey(const ValueKey('seb-reload')));
    expect(find.byType(UDialog), findsOneWidget);
    await tap(tester, find.text('取消'));
    await save(tester);
    expect((sent['save']!.single! as Map)['monitor'], containsPair('cover_on_blur', true));
  });

  testWidgets('the exam reset meanwhile: the monitor read again is nothing to save', (tester) async {
    var settings = withMonitor(locked: true);
    await openPage(tester, () => settings);
    await tap(tester, find.byKey(const ValueKey('exam-no-limits-add')));
    settings = withMonitor(cover: true);
    await tap(tester, find.byKey(const ValueKey('exam-no-limits-pick-u2')));
    expect(row(tester, 'seb-monitor-cover').value, isTrue);
    await expectNothingUnsaved(tester);
  });
}
