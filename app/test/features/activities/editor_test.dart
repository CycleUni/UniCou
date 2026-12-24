import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Future<FakeApi> staffApi(Routes extra) => signedInApi({...activityRoutes(), ...extra});

Future<void> fillChoice(WidgetTester tester, {String prompt = '1+1=?', List<String> options = const ['2', '3']}) async {
  await tester.enterText(find.byKey(const ValueKey('act-prompt')), prompt);
  for (var i = 0; i < options.length; i++) {
    await tester.enterText(find.byKey(ValueKey('opt-$i')), options[i]);
  }
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('from one question to another in place: the second question, not the first one again', (tester) async {
    final api = await staffApi({'GET /activities/q2': (_) async => json(activityJson(id: 'q2', title: '第二題'))});
    final c = await bootApp(tester, api, location: '/courses/c1/activities/q1');
    expect(find.text('第二題'), findsNothing);
    c.read(routerProvider).go('/courses/c1/activities/q2');
    await tester.pumpAndSettle();
    expect(find.text('第二題'), findsWidgets);
  });

  testWidgets('new single choice: prompt, options, one key, default 60 s → POST ready', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(activityJson(), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new');
    await fillChoice(tester);
    // Single choice: marking B after A leaves only B as the key.
    await tapKey(tester, 'opt-correct-0');
    await tapKey(tester, 'opt-correct-1');
    await tapKey(tester, 'act-save');
    expect(sent, {
      'kind': 'question',
      'folder_id': null,
      'status': 'ready',
      'anonymous': false,
      'allow_revise': false,
      'duration_sec': 60,
      'items': [
        {
          'type': 'single',
          'prompt': '1+1=?',
          'options': [
            {'label': '2', 'is_correct': false},
            {'label': '3', 'is_correct': true},
          ],
        },
      ],
    });
    // Saved: the actions for an existing question appear.
    expect(find.byKey(const ValueKey('act-play')), findsOneWidget);
  });

  testWidgets('multi choice keeps several keys; a third option; anonymous, revise, no limit, title', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(activityJson(type: 'multi'), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new');
    await tester.tap(find.text('多選題'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'opt-add');
    await fillChoice(tester, prompt: '質數？', options: ['2', '4', '5']);
    await tapKey(tester, 'opt-correct-0');
    await tapKey(tester, 'opt-correct-2');
    await tapKey(tester, 'act-anonymous');
    await tapKey(tester, 'act-allow-revise');
    await tapKey(tester, 'act-duration-unit');
    await tester.tap(find.text('不限時').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('act-title')), '第一週 小測');
    await tapKey(tester, 'act-save');
    expect(sent!['title'], '第一週 小測');
    expect(sent!['anonymous'], true);
    expect(sent!['allow_revise'], true);
    expect(sent!['duration_sec'], null);
    expect((sent!['items'] as List).single, {
      'type': 'multi',
      'prompt': '質數？',
      'options': [
        {'label': '2', 'is_correct': true},
        {'label': '4', 'is_correct': false},
        {'label': '5', 'is_correct': true},
      ],
    });
  });

  testWidgets('open answer has no options; save as draft', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(activityJson(type: 'text', status: 'draft'), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new');
    await tester.tap(find.text('問答題'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('opt-0')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('act-prompt')), '心得');
    await tapKey(tester, 'act-save-draft');
    expect(sent!['status'], 'draft');
    expect(sent!['items'], [
      {'type': 'text', 'prompt': '心得', 'options': <Object>[]},
    ]);
  });

  testWidgets('server field errors show next to the prompt and options', (tester) async {
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async => FakeResponse.error(
        422,
        'common.errValidation',
        extra: {
          'fields': {'items.0.prompt': 'activities.validation.promptRequired', 'items.0.options': 'activities.validation.needTwoOptions'},
        },
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new');
    await tapKey(tester, 'act-save');
    expect(find.text('請輸入題目'), findsOneWidget);
    expect(find.text('至少需要兩個選項'), findsOneWidget);
  });

  testWidgets('stale rev: overwrite re-reads the current rev and saves mine on top', (tester) async {
    final puts = <Map<String, dynamic>>[];
    var gets = 0;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(activityJson(rev: gets++ == 0 ? 2 : 5)),
      'PUT /activities/q1': (o) async {
        puts.add(bodyOf(o));
        return puts.length == 1
            ? FakeResponse.error(409, 'common.errConflict', extra: {'current_rev': 5})
            : json(activityJson(rev: 6, title: '改過'));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1');
    await tester.enterText(find.byKey(const ValueKey('act-title')), '改過');
    await tapKey(tester, 'act-save');
    expect(find.byKey(const ValueKey('conflict-overwrite')), findsOneWidget);
    await tapKey(tester, 'conflict-overwrite');
    expect([for (final p in puts) p['rev']], [2, 5]);
    expect(puts.last['title'], '改過');
  });

  testWidgets('stale rev: reload takes the other version', (tester) async {
    var gets = 0;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(gets++ == 0 ? activityJson(rev: 2) : activityJson(rev: 5, title: '別人的版本')),
      'PUT /activities/q1': (o) async => FakeResponse.error(409, 'common.errConflict'),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1');
    await tester.enterText(find.byKey(const ValueKey('act-title')), '我的');
    await tapKey(tester, 'act-save');
    await tapKey(tester, 'conflict-reload');
    expect(find.text('別人的版本'), findsOneWidget);
    expect(api.calls('PUT', '/activities/q1'), hasLength(1));
  });

  testWidgets('played question: content locked, saving sends only title and folder', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(activityJson(status: 'closed', rev: 4)),
      'PUT /activities/q1': (o) async {
        sent = bodyOf(o);
        return json(activityJson(status: 'closed', rev: 5, title: '新標題'));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1');
    expect(find.byKey(const ValueKey('act-locked')), findsOneWidget);
    expect(tester.widget<UTextField>(find.byKey(const ValueKey('act-prompt'))).enabled, isFalse);
    expect(find.byKey(const ValueKey('act-save-draft')), findsNothing);
    expect(find.text('再次開放'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('act-title')), '新標題');
    await tapKey(tester, 'act-save');
    expect(sent, {'rev': 4, 'title': '新標題', 'folder_id': null});
  });

  testWidgets('compact: leaving with unsaved edits asks first; keep editing stays, discard leaves', (tester) async {
    final api = await staffApi({});
    final c = await bootApp(tester, api, location: '/courses/c1/activities');
    unawaited(c.read(routerProvider).push<void>('/courses/c1/activities/new'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('act-prompt')), '還沒存');
    await tester.pump();
    // Cancel sits at the bottom left, save at the right.
    final cancel = tester.getTopLeft(find.byKey(const ValueKey('act-cancel')));
    expect(cancel.dx, lessThan(tester.getTopLeft(find.byKey(const ValueKey('act-save'))).dx));
    await tester.ensureVisible(find.byKey(const ValueKey('act-cancel')));
    await tester.tap(find.byKey(const ValueKey('act-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('有未儲存的變更'), findsOneWidget);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-prompt')), findsOneWidget);
    expect(find.text('還沒存'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('act-cancel')));
    await tester.tap(find.byKey(const ValueKey('act-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-prompt')), findsNothing);
  });

  testWidgets('compact: cancel without edits leaves at once', (tester) async {
    final api = await staffApi({});
    final c = await bootApp(tester, api, location: '/courses/c1/activities');
    unawaited(c.read(routerProvider).push<void>('/courses/c1/activities/new'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('act-cancel')));
    await tester.tap(find.byKey(const ValueKey('act-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('有未儲存的變更'), findsNothing);
    expect(find.byKey(const ValueKey('act-prompt')), findsNothing);
  });

  testWidgets('a refused field above the fold is brought into view and named by the save button', (tester) async {
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'items.0.prompt': 'activities.validation.promptRequired'},
        },
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(400, 640));
    await tapKey(tester, 'act-save');
    expect(find.text('尚未儲存，請修正標示的欄位'), findsOneWidget);
    final prompt = tester.getRect(find.byKey(const ValueKey('act-prompt')));
    expect(prompt.top, inInclusiveRange(0, 640));
  });
}
