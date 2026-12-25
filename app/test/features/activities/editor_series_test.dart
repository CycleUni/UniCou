import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'editor_ext_test.dart' show pickPng;

const large = Size(1280, 900);
const next = ValueKey('act-save-next');
final zh = AppLocalizationsZh();

/// A course whose bank holds what was created.
class Bank {
  final created = <Map<String, dynamic>>[];
  final keys = <Object?>[];

  /// The next create waits for this.
  Completer<void>? hold;

  /// Answers for the next creates, before they succeed again.
  final failures = <FakeResponse>[];

  Future<FakeApi> api([Routes extra = const {}]) => signedInApi({
    ...activityRoutes(),
    'GET /courses/c1/folders': (o) async => json({
      'results': [
        {'id': 'f1', 'name': '第一章', 'sort': 0},
      ],
    }),
    'GET /courses/c1/activities': (o) async => json({
      'results': [
        for (final (i, b) in created.indexed) activityRow(id: 'n${i + 1}', title: ((b['items'] as List).first as Map)['prompt'] as String),
      ],
      'next_cursor': null,
    }),
    'POST /courses/c1/activities': (o) async {
      keys.add(o.headers['Idempotency-Key']);
      await hold?.future;
      if (failures.isNotEmpty) return failures.removeAt(0);
      created.add(bodyOf(o));
      return json(activityJson(id: 'n${created.length}'), 201);
    },
    'GET /activities/n1': (_) async => json(activityJson(id: 'n1')),
    ...extra,
  });
}

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> tapKey(WidgetTester tester, String k) async {
  await tester.ensureVisible(key(k));
  await tester.pumpAndSettle();
  await tester.tap(key(k));
  await tester.pumpAndSettle();
}

Future<void> fill(WidgetTester tester, String prompt, [List<String> options = const ['甲', '乙']]) async {
  await tester.enterText(key('act-prompt'), prompt);
  for (final (i, o) in options.indexed) {
    await tester.enterText(key('opt-$i'), o);
  }
  await tester.pump();
}

String typed(WidgetTester tester, String k) => tester.widget<UTextField>(key(k)).controller!.text;

bool focused(WidgetTester tester, String k) =>
    tester.widget<EditableText>(find.descendant(of: key(k), matching: find.byType(EditableText))).focusNode.hasFocus;

/// Back, once the note over the page's head is gone.
Future<void> back(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(UBackButton));
  await tester.pumpAndSettle();
}

Future<void> ctrlS(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

/// The bank, with the editor for a new question opened over it as a teacher does.
Future<void> openNew(WidgetTester tester, FakeApi api, {Size size = const Size(390, 844), bool png = false}) async {
  await bootApp(tester, api, location: '/courses/c1/activities', size: size, extra: [if (png) pickPng]);
  await tapKey(tester, 'new-activity');
}

void main() {
  setUp(hideToast);

  testWidgets('three questions in a row: three creates, each its own, sharing the settings of the series only', (tester) async {
    final bank = Bank();
    final api = await bank.api();
    await openNew(tester, api);
    await tester.enterText(key('act-title'), '自訂標題');
    await tester.tap(find.text(zh.actTypeMulti));
    await tester.pumpAndSettle();
    await tapKey(tester, 'opt-add');
    await fill(tester, '第一題', ['甲', '乙', '丙']);
    await tapKey(tester, 'opt-correct-2');
    await tapKey(tester, 'act-misconceptions');
    await tester.enterText(key('opt-misconception-0'), '誤解');
    await tapKey(tester, 'act-anonymous');
    await tapKey(tester, 'act-allow-revise');
    await tester.enterText(key('act-duration-value'), '2');
    await tapKey(tester, 'act-folder');
    await tester.tap(find.text('第一章').last);
    await tester.pumpAndSettle();
    await tapKey(tester, 'act-save-next');

    expect(find.text(zh.actSavedNext), findsOneWidget);
    expect([for (final a in tester.takeAnnouncements()) a.message], contains(zh.actSavedNext));
    for (final k in ['act-title', 'act-prompt', 'opt-0', 'opt-1', 'opt-2', 'opt-misconception-0', 'opt-misconception-2']) {
      expect(typed(tester, k), isEmpty, reason: k);
    }
    expect(key('opt-3'), findsNothing);
    expect(focused(tester, 'act-prompt'), isTrue);
    // Still the editor of a new question.
    expect(key('act-play'), findsNothing);
    expect(key('act-kind'), findsOneWidget);

    await fill(tester, '第二題', ['1', '2', '3']);
    await tapKey(tester, 'act-save-next');
    await fill(tester, '第三題', ['4', '5', '6']);
    await tapKey(tester, 'act-save-next');

    expect([for (final b in bank.created) ((b['items'] as List).single as Map)['prompt']], ['第一題', '第二題', '第三題']);
    expect(bank.keys.toSet(), hasLength(3));
    expect(api.requests.where((r) => r.method == 'PUT' && r.path.startsWith('/activities')), isEmpty);
    expect(bank.created.first['title'], '自訂標題');
    for (final b in bank.created) {
      expect(
        (b['kind'], b['status'], b['folder_id'], b['anonymous'], b['allow_revise'], b['duration_sec']),
        ('question', 'ready', 'f1', true, true, 120),
      );
      expect(((b['items'] as List).single as Map)['type'], 'multi');
    }
    expect(bank.created[1].containsKey('title'), isFalse);
    expect(((bank.created[1]['items'] as List).single as Map)['options'], [
      for (final l in ['1', '2', '3']) {'label': l, 'is_correct': false},
    ]);

    // One step back is the bank, with all three, and nothing is asked on the way.
    await back(tester);
    expect(find.text(zh.actUnsavedTitle), findsNothing);
    expect(key('act-prompt'), findsNothing);
    for (final id in ['n1', 'n2', 'n3']) {
      expect(key('activity-$id'), findsOneWidget);
    }
  });

  testWidgets('the page is back at its top', (tester) async {
    final bank = Bank();
    await openNew(tester, await bank.api(), size: const Size(900, 700));
    final top = tester.getTopLeft(key('act-kind')).dy;
    await fill(tester, '第一題');
    await tester.ensureVisible(key('act-save'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(key('act-kind')).dy, lessThan(top));
    await tapKey(tester, 'act-save-next');
    expect(tester.getTopLeft(key('act-kind')).dy, top);
  });

  testWidgets('beside the list: it shows each new question, the editor stays, and only typing makes leaving ask', (tester) async {
    final bank = Bank();
    await openNew(
      tester,
      await bank.api({'GET /activities/n1': (_) async => json(activityJson(id: 'n1', title: '開啟的題目'))}),
      size: large,
    );
    await fill(tester, '第一題');
    await tapKey(tester, 'act-save-next');
    expect(key('activity-n1'), findsOneWidget);
    expect(typed(tester, 'act-prompt'), isEmpty);
    await tester.enterText(key('act-prompt'), '打到一半');
    await tester.pump();
    await tapKey(tester, 'activity-n1');
    expect(find.text(zh.actUnsavedTitle), findsOneWidget);
    await tester.tap(find.text(zh.cancel).last);
    await tester.pumpAndSettle();
    await tester.enterText(key('act-prompt'), '');
    await tester.pump();
    await tapKey(tester, 'activity-n1');
    expect(find.text(zh.actUnsavedTitle), findsNothing);
    expect(find.text('開啟的題目'), findsWidgets);
  });

  testWidgets('the next question, once typed in, asks before it is left', (tester) async {
    final bank = Bank();
    await openNew(tester, await bank.api());
    await fill(tester, '第一題');
    await tapKey(tester, 'act-save-next');
    await tester.enterText(key('act-prompt'), '第二題');
    await tester.pump();
    await back(tester);
    expect(find.text(zh.actUnsavedTitle), findsOneWidget);
    await tapKey(tester, 'confirm-ok');
    expect(key('activity-n1'), findsOneWidget);
  });

  testWidgets('a failed save keeps the question and its key; the next one has neither the error nor the key', (tester) async {
    final bank = Bank()
      ..failures.addAll([
        FakeResponse.error(503, 'common.errUnavailable'),
        FakeResponse.error(
          400,
          'common.errValidation',
          extra: {
            'fields': {'items.0.prompt': 'activities.validation.promptRequired'},
          },
        ),
      ]);
    await openNew(tester, await bank.api());
    await fill(tester, '第一題');
    await tapKey(tester, 'opt-correct-1');
    for (final error in [zh.err_common_errUnavailable, zh.v_activities_validation_promptRequired]) {
      await tapKey(tester, 'act-save-next');
      expect(find.text(error), findsOneWidget);
      expect(find.text(zh.actSavedNext), findsNothing);
      expect(
        [
          for (final k in ['act-prompt', 'opt-0', 'opt-1']) typed(tester, k),
        ],
        ['第一題', '甲', '乙'],
      );
    }
    await tapKey(tester, 'act-save-next');
    expect(find.text(zh.v_activities_validation_promptRequired), findsNothing);
    expect(((bank.created.single['items'] as List).single as Map)['options'], [
      {'label': '甲', 'is_correct': false},
      {'label': '乙', 'is_correct': true},
    ]);
    await fill(tester, '第二題');
    await tapKey(tester, 'act-save-next');
    expect(bank.keys, hasLength(4));
    expect(bank.keys.take(3).toSet(), hasLength(1));
    expect(bank.keys.last, isNot(bank.keys.first));
  });

  testWidgets('pressing twice, or save right after it, creates one question', (tester) async {
    final bank = Bank()..hold = Completer();
    await openNew(tester, await bank.api());
    await fill(tester, '第一題');
    await tester.ensureVisible(key('act-save'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(next));
    await tester.tap(find.byKey(next));
    await tester.tap(key('act-save'));
    await ctrlS(tester);
    await tester.pump();
    await tester.tap(find.byKey(next), warnIfMissed: false);
    await tester.pump();
    bank.hold!.complete();
    await tester.pumpAndSettle();
    expect(bank.keys, hasLength(1));
    expect(typed(tester, 'act-prompt'), isEmpty);
  });

  testWidgets('pictures, marked areas and answers do not come along; the tolerance does', (tester) async {
    var n = 0;
    final bank = Bank();
    final api = await bank.api({
      'POST /uploads': (o) async {
        final fid = 'm${++n}';
        return json({'file_id': fid, 'upload_url': '/api/v1/uploads/$fid', 'upload_token': 'tok', 'expires_in': 900, 'max_bytes': 1}, 201);
      },
      'PUT /uploads/m1': (o) async => json({'file_id': 'm1', 'size': 1}, 201),
      'PUT /uploads/m2': (o) async => json({'file_id': 'm2', 'size': 1}, 201),
    });
    await openNew(tester, api, size: const Size(900, 1600), png: true);
    await fill(tester, '哪一張是貓？');
    for (final k in ['item-media', 'opt-media-1']) {
      await tapKey(tester, '$k-pick');
      await tapKey(tester, 'pick-gallery');
    }
    await tapKey(tester, 'act-save-next');
    expect(((bank.created.single['items'] as List).single as Map)['media_file_id'], 'm1');
    expect(key('item-media-remove'), findsNothing);
    expect(key('opt-media-1-remove'), findsNothing);
    await tester.tap(find.text(zh.actTypeNumeric));
    await tester.pumpAndSettle();
    await tester.enterText(key('act-prompt'), '{a} 的兩倍');
    await tester.enterText(key('numeric-formula'), 'a*2');
    await tester.enterText(key('numeric-tolerance'), '0.5');
    await tapKey(tester, 'act-save-next');
    await tester.enterText(key('act-prompt'), '{a} 的三倍');
    await tapKey(tester, 'act-save-next');
    final third = (bank.created[2]['items'] as List).single as Map;
    expect(third.containsKey('media_file_id'), isFalse);
    expect((third['type'], (third['numeric'] as Map)['formula']), ('numeric', ''));
    expect((third['numeric'] as Map)['tolerance'], {'mode': 'abs', 'value': 0.5});
  });

  testWidgets('an ordering question is followed by one with as many empty steps', (tester) async {
    final bank = Bank();
    await bootApp(
      tester,
      await bank.api(),
      location: '/courses/c1/activities/new',
      size: const Size(900, 2000),
      config: const AppConfig(webAuthMode: 'cookie', orderingEnabled: true),
    );
    await tester.tap(find.text(zh.actTypeOrdering));
    await tester.pumpAndSettle();
    await tapKey(tester, 'order-step-add');
    await tester.enterText(key('act-prompt'), '排好');
    for (var i = 0; i < 5; i++) {
      await tester.enterText(key('order-step-$i'), '步驟 $i');
    }
    await tapKey(tester, 'act-save-next');
    expect(bank.created, hasLength(1));
    expect([for (var i = 0; i < 5; i++) typed(tester, 'order-step-$i')], List.filled(5, ''));
    expect(key('order-step-5'), findsNothing);
  });

  testWidgets('only a new single question has the button', (tester) async {
    final bank = Bank();
    final c = await bootApp(tester, await bank.api(), location: '/courses/c1/activities/new', size: const Size(900, 1600));
    expect(find.byKey(next), findsOneWidget);
    for (final kind in [zh.actKindSet, zh.examKind, zh.actKindPeer]) {
      await tester.tap(find.descendant(of: key('act-kind'), matching: find.text(kind)));
      await tester.pumpAndSettle();
      expect(find.byKey(next), findsNothing, reason: kind);
    }
    await tester.tap(find.descendant(of: key('act-kind'), matching: find.text(zh.actKindQuestion)));
    await tester.pumpAndSettle();
    // Saved the usual way it is an existing question.
    await fill(tester, '第一題');
    await tapKey(tester, 'act-save');
    expect(key('act-play'), findsOneWidget);
    expect(find.byKey(next), findsNothing);
    c.read(routerProvider).go('/courses/c1/activities/q1');
    await tester.pumpAndSettle();
    expect(key('act-save'), findsOneWidget);
    expect(find.byKey(next), findsNothing);
  });

  testWidgets('Ctrl+S is the save button', (tester) async {
    final bank = Bank();
    await openNew(tester, await bank.api());
    await fill(tester, '第一題');
    await ctrlS(tester);
    await tester.pumpAndSettle();
    expect(bank.created.single['status'], 'ready');
    expect(key('act-play'), findsOneWidget);
  });

  testWidgets('Ctrl+S again while a short exam is being confirmed asks nothing more', (tester) async {
    final bank = Bank();
    await openNew(tester, await bank.api(), size: large);
    await tester.tap(find.descendant(of: key('act-kind'), matching: find.text(zh.examKind)));
    await tester.pumpAndSettle();
    await fill(tester, '第一題');
    await tester.enterText(key('act-title'), '小考');
    await tester.enterText(key('act-duration-value'), '5');
    await tester.pump();
    await ctrlS(tester);
    await tester.pumpAndSettle();
    await ctrlS(tester);
    await tester.pumpAndSettle();
    expect(find.text(zh.examShortDurationTitle), findsOneWidget);
    await tapKey(tester, 'confirm-ok');
    expect(bank.keys, hasLength(1));
  });
}
