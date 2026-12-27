import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/activities/question_import.dart';
import 'package:unicou_app/features/questions/question_set_models.dart';
import 'package:unicou_app/features/safety/safety_repository.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';
import 'package:unicou_app/shared/projector/projector_qr.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> choice(String id, String prompt, {String type = 'single', bool keyed = true}) => {
  'id': id,
  'type': type,
  'prompt': prompt,
  'options': [
    {'id': '$id-a', 'label': '甲', 'is_correct': keyed, 'misconception': null, 'media_file_id': null},
    {'id': '$id-b', 'label': '乙', 'is_correct': false, 'misconception': '以為是乙', 'media_file_id': null},
  ],
  'allow_other': false,
  'correct_text': null,
  'tags': ['期中'],
  'chapter': '第一章',
  'media_file_id': null,
};

Map<String, Object?> written(String id, String prompt, [String? key]) => {
  ...choice(id, prompt),
  'type': 'text',
  'options': <Object>[],
  'correct_text': key,
};

Map<String, Object?> meta(String id, String title, {int count = 4, int rev = 0}) => {
  'id': id,
  'title': title,
  'item_count': count,
  'bytes': 100,
  'rev': rev,
  'created_at': 1,
  'updated_at': 1790000000000,
};

final shareA = 'a' * 43;
final shareB = 'b' * 43;

/// What somebody else's share link answers.
Map<String, Object?> sharedSet({String title = '消費者行為重點'}) => {
  'mine': false,
  'id': 's9',
  'title': title,
  'item_count': 2,
  'updated_at': 1,
  'owner': {'id': 'u9', 'display_name': '林同學'},
  'items': [
    {
      'id': 'x1',
      'type': 'single',
      'prompt': '哪一個 P 和廣告最有關？',
      'options': [
        {'id': 'a', 'label': '產品'},
        {'id': 'b', 'label': '推廣'},
      ],
      'allow_other': false,
      'tags': <String>[],
      'chapter': '第二章',
      'has_answer': true,
    },
    {
      'id': 'x2',
      'type': 'text',
      'prompt': '心得',
      'options': <Object>[],
      'allow_other': false,
      'tags': <String>[],
      'chapter': null,
      'has_answer': false,
    },
  ],
};

/// A backend with one set `s1`; [progress] is what the server holds.
class SetBackend {
  SetBackend({List<Map<String, Object?>>? items, this.progress = const {}, this.history = const []})
    : items = items ?? [choice('q1', '第一題'), choice('q2', '投票', keyed: false), written('q3', '首都？', '台北\nTaipei'), written('q4', '心得')];

  List<Map<String, Object?>> items;
  Map<String, Object?> progress;
  List<Map<String, Object?>> history;
  int rev = 0;
  String title = '期中複習';
  int saveStatus = 204;
  bool conflictOnce = false;
  String? shareToken;

  /// Keeps the first save waiting.
  Completer<void>? hold;

  Map<String, Object?> get _meta => meta('s1', title, count: items.length, rev: rev);

  Routes routes() => {
    'GET /me/question-sets': (o) async => json({
      'sets': [_meta],
    }),
    'GET /me/question-sets/s1': (o) async => json({
      ..._meta,
      'items': items,
      'progress': progress,
      'history': history,
      'share': shareToken == null ? null : {'token': shareToken, 'shared_at': 1},
    }),
    'POST /me/question-sets/s1/share': (o) async {
      if (shareToken == null || bodyOf(o)['renew'] == true) shareToken = shareToken == null ? shareA : shareB;
      return json({'token': shareToken, 'shared_at': 1});
    },
    'DELETE /me/question-sets/s1/share': (o) async {
      shareToken = null;
      return const FakeResponse(204);
    },
    'PATCH /me/question-sets/s1': (o) async {
      final body = bodyOf(o);
      if (conflictOnce) {
        conflictOnce = false;
        rev = 7;
        items = [...items, choice('q9', '別處新增')];
        return FakeResponse.error(409, 'common.errConflict');
      }
      if (body['rev'] != rev) return FakeResponse.error(409, 'common.errConflict');
      rev++;
      if (body['title'] case final String t) title = t;
      if (body['items'] case final List<dynamic> l) items = [for (final i in l) (i as Map).cast<String, Object?>()];
      return json({..._meta, if (body.containsKey('items')) 'items': items});
    },
    'DELETE /me/question-sets/s1': (o) async => const FakeResponse(204),
    'PUT /me/question-sets/s1/progress': (o) async {
      final held = hold;
      hold = null;
      if (held != null) await held.future;
      if (saveStatus != 204) return FakeResponse.error(saveStatus, 'common.errUnavailable');
      progress = (bodyOf(o)['items'] as Map).cast<String, Object?>();
      final known = {for (final r in history) r['id']};
      history = [
        for (final r in (bodyOf(o)['sessions'] as List).cast<Map<String, dynamic>>())
          if (!known.contains(r['id'])) {...r, 'via': 'app'},
        ...history,
      ];
      return const FakeResponse(204);
    },
  };
}

Future<void> tapKey(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

final l10nZh = AppLocalizationsZh();
const saves = '/me/question-sets/s1/progress';

void main() {
  group('sections', () {
    testWidgets('students start with the review; the sets are asked for once, when first opened', (tester) async {
      final api = await signedInApi({...courseRoutes(), ...SetBackend().routes()}, me: meJson(role: 'student'));
      final c = await bootApp(tester, api);
      await tester.tap(find.text('練習'));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/questions');
      expect(find.byKey(const ValueKey('study-page')), findsOneWidget);
      expect(api.calls('GET', '/me/question-sets'), isEmpty);
      await tapKey(tester, 'questions-sets');
      expect(currentPath(c), '/questions?tab=sets');
      expect(find.text('期中複習'), findsOneWidget);
      await tapKey(tester, 'questions-review');
      await tapKey(tester, 'questions-sets');
      expect(api.calls('GET', '/me/question-sets'), hasLength(1));
      expect(api.calls('GET', '/me/review/queue'), hasLength(1));
    });

    testWidgets('the review is read again on return only after 15 minutes', (tester) async {
      var now = DateTime(2026, 12, 1, 9);
      final api = await signedInApi(courseRoutes(), me: meJson(role: 'student'));
      final c = await bootApp(tester, api, location: '/questions', extra: [clockProvider.overrideWithValue(() => now)]);
      Future<void> awayFor(Duration d) async {
        c.read(routerProvider).go('/courses');
        await tester.pumpAndSettle();
        now = now.add(d);
        c.read(routerProvider).go('/questions');
        await tester.pumpAndSettle();
      }

      await awayFor(const Duration(minutes: 5));
      expect(api.calls('GET', '/me/review/queue'), hasLength(1));
      await awayFor(const Duration(minutes: 11));
      expect(api.calls('GET', '/me/review/queue'), hasLength(2));
    });

    testWidgets('teachers start with their sets, without a review request', (tester) async {
      final api = await signedInApi({...courseRoutes(), ...SetBackend().routes()});
      await bootApp(tester, api, location: '/questions');
      expect(find.byKey(const ValueKey('qset-s1')), findsOneWidget);
      expect(api.requests.where((r) => r.path.startsWith('/me/review')), isEmpty);
    });

    testWidgets('a failure is not retried by itself; the button asks again', (tester) async {
      var fail = true;
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /me/question-sets': (o) async => fail ? FakeResponse.error(500, 'common.errInternal') : json({'sets': <Object>[]}),
      });
      await bootApp(tester, api, location: '/questions?tab=sets');
      await tester.pump(const Duration(minutes: 2));
      expect(api.calls('GET', '/me/question-sets'), hasLength(1));
      fail = false;
      await tester.tap(find.text('重試'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qset-empty')), findsOneWidget);
      expect(api.calls('GET', '/me/question-sets'), hasLength(2));
    });

    testWidgets('rename and delete change the list without reading it again', (tester) async {
      final api = await signedInApi({...courseRoutes(), ...SetBackend().routes()});
      await bootApp(tester, api, location: '/questions?tab=sets');
      await tapKey(tester, 'qset-menu-s1');
      await tapKey(tester, 'qset-rename');
      await tester.enterText(find.byKey(const ValueKey('qset-name')), '期末');
      await tapKey(tester, 'qset-name-save');
      expect(find.text('期末'), findsOneWidget);
      await tapKey(tester, 'qset-menu-s1');
      await tapKey(tester, 'qset-delete');
      await tester.tap(find.text('刪除').last);
      await tester.pumpAndSettle();
      expect(api.calls('DELETE', '/me/question-sets/s1'), hasLength(1));
      expect(find.byKey(const ValueKey('qset-empty')), findsOneWidget);
      expect(api.calls('GET', '/me/question-sets'), hasLength(1));
    });

    testWidgets('a link to a set opens it over the sets, and back returns there', (tester) async {
      final api = await signedInApi({...courseRoutes(), ...SetBackend().routes()}, me: meJson(role: 'student'));
      await bootApp(tester, api, location: '/questions/s1');
      expect(find.byKey(const ValueKey('qset-items')), findsOneWidget);
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qset-list')), findsOneWidget);
    });
  });

  group('import', () {
    Future<FakeApi> importApi(Future<FakeResponse> Function(RequestOptions o) create) => signedInApi({
      ...courseRoutes(list: [courseSummary('c1', '微積分')]),
      ...SetBackend().routes(),
      'POST /me/question-sets/preview': (o) async => json({
        'total': 1,
        'valid_count': 1,
        'error_count': 0,
        'new_folders': <Object>[],
        'rows': [
          {'row': 2, 'type': 'text', 'prompt': '首都？', 'options': <Object>[], 'errors': <Object>[]},
        ],
      }),
      'POST /me/question-sets': create,
    });
    final file = questionFilePickerProvider.overrideWithValue(
      () async => [PickedSheet('第三章.csv', Uint8List.fromList(utf8.encode('type,prompt\ntext,首都？')))],
    );

    testWidgets('preview, name from the file, a resend keeps its key, then the course dialog', (tester) async {
      final keys = <Object?>[];
      final api = await importApi((o) async {
        keys.add(o.headers['Idempotency-Key']);
        expect(o.queryParameters, {'title': '第三章'});
        return keys.length == 1
            ? FakeResponse.error(503, 'common.errUnavailable')
            : FakeResponse(201, {...meta('s1', '第三章', count: 1), 'skipped': 0});
      });
      final c = await bootApp(tester, api, location: '/questions?tab=sets', extra: [file]);
      await tapKey(tester, 'qset-import');
      expect(find.textContaining('圖片會一起匯入'), findsOneWidget);
      await tapKey(tester, 'qimp-pick');
      expect(find.byKey(const ValueKey('qimp-row-2')), findsOneWidget);
      // Questions of an own set have no draft or ready state.
      expect(find.byKey(const ValueKey('qimp-status')), findsNothing);
      await tapKey(tester, 'qimp-commit');
      await tapKey(tester, 'qimp-commit');
      expect(keys, hasLength(2));
      expect(keys.first, isNotNull);
      expect(keys.toSet(), hasLength(1));
      await tapKey(tester, 'qimp-add-to-course');
      expect(currentPath(c), '/questions/s1?select=all');
      expect(find.text('已選 4 題'), findsOneWidget);
    });

    testWidgets('no room left: the server\'s reason is shown', (tester) async {
      final api = await importApi((o) async => FakeResponse.error(409, 'qset.errStorageFull'));
      await bootApp(tester, api, location: '/questions/import', extra: [file]);
      await tapKey(tester, 'qimp-pick');
      await tapKey(tester, 'qimp-commit');
      expect(find.text(l10nZh.err_qset_errStorageFull), findsOneWidget);
      expect(find.byKey(const ValueKey('qimp-row-2')), findsOneWidget);
    });

    testWidgets('a bundle into a personal set proposes the bundle default title', (tester) async {
      final bundlePicker = questionFilePickerProvider.overrideWithValue(
        () async => [
          PickedSheet('q1.xlsx', Uint8List.fromList([0x50, 0x4b, 1])),
          PickedSheet('q2.xlsx', Uint8List.fromList([0x50, 0x4b, 2])),
        ],
      );
      final api = await signedInApi({
        ...courseRoutes(list: [courseSummary('c1', '微積分')]),
        ...SetBackend().routes(),
        'POST /me/question-sets/preview': (o) async => json({
          'format': 'bundle',
          'total': 2,
          'valid_count': 2,
          'error_count': 0,
          'new_folders': <Object>[],
          'rows': [
            {'row': 1, 'type': 'text', 'prompt': 'Q1', 'options': <Object>[], 'errors': <Object>[], 'source': 'q1.xlsx'},
            {'row': 2, 'type': 'text', 'prompt': 'Q2', 'options': <Object>[], 'errors': <Object>[], 'source': 'q2.xlsx'},
          ],
        }),
        'POST /me/question-sets': (o) async {
          expect(o.queryParameters, {'title': '匯入的題目'});
          return FakeResponse(201, {...meta('s1', '匯入的題目', count: 2), 'skipped': 0});
        },
      });
      await bootApp(tester, api, location: '/questions/import', extra: [bundlePicker]);
      await tapKey(tester, 'qimp-pick');
      final titleField = tester.widget<UTextField>(find.byKey(const ValueKey('qimp-set-title')));
      expect(titleField.controller?.text, '匯入的題目');
      await tapKey(tester, 'qimp-commit');
      expect(find.byKey(const ValueKey('qimp-open-set')), findsOneWidget);
    });
  });

  group('editing', () {
    testWidgets('one question changes, everything else is sent back untouched', (tester) async {
      final b = SetBackend();
      final untouched = b.items.sublist(1);
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-item-q1');
      await tester.enterText(find.byKey(const ValueKey('qedit-prompt')), '改過的第一題');
      await tapKey(tester, 'qedit-correct-1');
      await tapKey(tester, 'qedit-save');
      expect(find.byKey(const ValueKey('qset-items')), findsOneWidget);
      expect(find.textContaining('改過的第一題'), findsOneWidget);
      expect(b.items.sublist(1), untouched);
      final q1 = b.items.first;
      expect((q1['id'], q1['chapter']), ('q1', '第一章'));
      expect(q1['tags'], ['期中']);
      final options = (q1['options']! as List).cast<Map<String, dynamic>>();
      expect([for (final o in options) o['is_correct']], [false, true]);
      expect([for (final o in options) o['misconception']], [null, '以為是乙']);
    });

    testWidgets('changed elsewhere: the latest set is read, the form stays, and saving again keeps both', (tester) async {
      final b = SetBackend()..conflictOnce = true;
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-item-q1');
      await tester.enterText(find.byKey(const ValueKey('qedit-prompt')), '我的版本');
      await tapKey(tester, 'qedit-save');
      expect(find.byKey(const ValueKey('qedit-conflict')), findsOneWidget);
      expect(find.text('我的版本'), findsOneWidget);
      expect(b.items.first['prompt'], '第一題');
      await tapKey(tester, 'qedit-save');
      expect(b.items.first['prompt'], '我的版本');
      expect(b.items.last['id'], 'q9');
    });

    testWidgets('a new question needs its texts; leaving with changes asks first', (tester) async {
      final b = SetBackend();
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-add-question');
      await tapKey(tester, 'qedit-save');
      expect(api.calls('PATCH', '/me/question-sets/s1'), isEmpty);
      expect(find.text(l10nZh.v_activities_validation_promptRequired), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('qedit-prompt')), '新題');
      await tester.pump();
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-discard')), findsOneWidget);
      await tapKey(tester, 'unsaved-discard');
      expect(find.byKey(const ValueKey('qset-items')), findsOneWidget);
    });

    String typed(WidgetTester tester, String key) => tester.widget<UTextField>(find.byKey(ValueKey(key))).controller!.text;

    Future<void> fill(WidgetTester tester, String prompt, [List<String> options = const ['甲', '乙']]) async {
      await tester.enterText(find.byKey(const ValueKey('qedit-prompt')), prompt);
      for (final (i, o) in options.indexed) {
        await tester.enterText(find.byKey(ValueKey('qedit-option-$i')), o);
      }
      await tester.pump();
    }

    Future<void> ctrlS(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }

    testWidgets('three questions in a row: each its own id, the type and the number of options stay', (tester) async {
      hideToast();
      final b = SetBackend(items: []);
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-add-question');
      await tester.tap(find.byKey(const ValueKey('qedit-type')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nZh.actTypeMulti).last);
      await tester.pumpAndSettle();
      await tapKey(tester, 'qedit-add-option');
      await fill(tester, '第一題', ['甲', '乙', '丙']);
      await tapKey(tester, 'qedit-correct-2');
      await tapKey(tester, 'qedit-save-next');

      expect(find.text(l10nZh.actSavedNext), findsOneWidget);
      expect([for (final a in tester.takeAnnouncements()) a.message], contains(l10nZh.actSavedNext));
      for (final k in ['qedit-prompt', 'qedit-option-0', 'qedit-option-1', 'qedit-option-2']) {
        expect(typed(tester, k), isEmpty, reason: k);
      }
      expect(find.byKey(const ValueKey('qedit-option-3')), findsNothing);
      // The unfilled fields are not marked as wrong before a save is tried.
      expect(find.text(l10nZh.v_activities_validation_promptRequired), findsNothing);
      final prompt = find.descendant(of: find.byKey(const ValueKey('qedit-prompt')), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(prompt).focusNode.hasFocus, isTrue);
      expect(tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels, 0);

      await fill(tester, '第二題', ['1', '2', '3']);
      await tapKey(tester, 'qedit-save-next');
      await fill(tester, '第三題', ['4', '5', '6']);
      await tapKey(tester, 'qedit-save-next');
      expect([for (final i in b.items) i['prompt']], ['第一題', '第二題', '第三題']);
      expect({for (final i in b.items) i['id']}, hasLength(3));
      expect({for (final i in b.items) i['type']}, {'multi'});
      final options = [for (final i in b.items) ...(i['options']! as List).cast<Map<String, dynamic>>()];
      expect({for (final o in options) o['id']}, hasLength(9));
      expect([for (final o in options) o['is_correct']], [false, false, true, for (var i = 0; i < 6; i++) false]);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-discard')), findsNothing);
      expect(find.byKey(const ValueKey('qset-items')), findsOneWidget);
      for (final p in ['第一題', '第二題', '第三題']) {
        expect(find.textContaining(p), findsOneWidget);
      }
    });

    testWidgets('a text question is followed by a text question, without its answers; typing makes leaving ask', (tester) async {
      final b = SetBackend();
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-add-question');
      await tester.tap(find.byKey(const ValueKey('qedit-type')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nZh.actTypeText).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('qedit-prompt')), '首都？');
      await tester.enterText(find.byKey(const ValueKey('qedit-answers')), '台北');
      await tapKey(tester, 'qedit-save-next');
      expect(typed(tester, 'qedit-answers'), isEmpty);
      await tester.enterText(find.byKey(const ValueKey('qedit-prompt')), '下一題');
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      await tapKey(tester, 'unsaved-discard');
      expect(find.byKey(const ValueKey('qset-items')), findsOneWidget);
      expect(b.items, hasLength(5));
    });

    testWidgets('a refused or conflicting save keeps the question, and the next starts without the notice', (tester) async {
      final b = SetBackend();
      final routes = b.routes();
      final patch = routes['PATCH /me/question-sets/s1']!;
      var fail = true;
      final api = await signedInApi({
        ...courseRoutes(),
        ...routes,
        'PATCH /me/question-sets/s1': (o) async => fail ? FakeResponse.error(503, 'common.errUnavailable') : patch(o),
      });
      await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-add-question');
      await fill(tester, '新題');
      await tapKey(tester, 'qedit-save-next');
      expect(find.text(l10nZh.err_common_errUnavailable), findsOneWidget);
      expect((typed(tester, 'qedit-prompt'), typed(tester, 'qedit-option-1')), ('新題', '乙'));
      fail = false;
      b.conflictOnce = true;
      await tapKey(tester, 'qedit-save-next');
      expect(find.byKey(const ValueKey('qedit-conflict')), findsOneWidget);
      expect(typed(tester, 'qedit-prompt'), '新題');
      await tapKey(tester, 'qedit-save-next');
      expect(find.byKey(const ValueKey('qedit-conflict')), findsNothing);
      expect(typed(tester, 'qedit-prompt'), isEmpty);
      expect([for (final i in b.items.skip(4)) i['prompt']], ['別處新增', '新題']);
    });

    testWidgets('pressing twice saves once, and nothing typed meanwhile is lost', (tester) async {
      final b = SetBackend();
      final routes = b.routes();
      final patch = routes['PATCH /me/question-sets/s1']!;
      final hold = Completer<void>();
      final api = await signedInApi({
        ...courseRoutes(),
        ...routes,
        'PATCH /me/question-sets/s1': (o) async {
          await hold.future;
          return patch(o);
        },
      });
      await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-add-question');
      await fill(tester, '新題');
      final next = find.byKey(const ValueKey('qedit-save-next'));
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.tap(next);
      await tester.tap(find.byKey(const ValueKey('qedit-save')));
      await ctrlS(tester);
      await tester.pump();
      for (final k in ['qedit-prompt', 'qedit-option-0']) {
        expect(tester.widget<UTextField>(find.byKey(ValueKey(k))).readOnly, isTrue);
      }
      hold.complete();
      await tester.pumpAndSettle();
      expect(api.calls('PATCH', '/me/question-sets/s1'), hasLength(1));
      expect(b.items, hasLength(5));
      expect(typed(tester, 'qedit-prompt'), isEmpty);
    });

    testWidgets('an existing question, or the last a set can hold, has no next one', (tester) async {
      const max = 6;
      const config = AppConfig(passwordSignIn: true, webAuthMode: 'cookie', questionSetItemsMax: max);
      final b = SetBackend(items: [for (var i = 0; i < max - 2; i++) written('q$i', '第 $i 題')]);
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      final next = find.byKey(const ValueKey('qedit-save-next'));
      await bootApp(tester, api, location: '/questions/s1/edit?item=q1', config: config);
      expect(find.byKey(const ValueKey('qedit-save')), findsOneWidget);
      expect(next, findsNothing);
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      await tapKey(tester, 'qset-add-question');
      await fill(tester, '倒數第二題');
      await tapKey(tester, 'qedit-save-next');
      expect(b.items, hasLength(max - 1));
      expect(find.byKey(const ValueKey('qedit-save')), findsOneWidget);
      expect(next, findsNothing);
    });

    testWidgets('Ctrl+S is the save button', (tester) async {
      final b = SetBackend();
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-add-question');
      await fill(tester, '新題');
      await ctrlS(tester);
      await tester.pumpAndSettle();
      expect(b.items.last['prompt'], '新題');
      expect(find.byKey(const ValueKey('qset-items')), findsOneWidget);
    });
  });

  group('practice', () {
    test('results merge onto the saved ones, without questions that are gone', () {
      final items = [for (final i in SetBackend().items) SetItem.fromJson(i)];
      const old = ItemProgress(lastCorrect: false, wrongCount: 2, at: 1);
      final merged = mergeProgress(const {'q1': old, 'q2': old, 'gone': old}, {'q1': false, 'q3': true}, items: items, at: 9);
      expect(merged.keys, {'q1', 'q2', 'q3'});
      expect((merged['q1']!.wrongCount, merged['q1']!.at), (3, 9));
      expect((merged['q2']!.wrongCount, merged['q2']!.at), (2, 1));
      expect((merged['q3']!.lastCorrect, merged['q3']!.wrongCount), (true, 0));
      expect(items[2].checkText(' taipei '), isTrue);
      expect(items[2].checkText('高雄'), isFalse);
      expect(items[3].checkText('x'), isNull);
    });

    testWidgets('a whole round answers on the device and sends the results once, at the end', (tester) async {
      final b = SetBackend(
        progress: {
          'q1': {'last_correct': true, 'wrong_count': 1, 'at': 5},
        },
      );
      final api = await signedInApi({...courseRoutes(), ...b.routes()}, me: meJson(role: 'student'));
      await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-practice-all');
      final before = api.requests.length;
      // Wrong.
      await tapKey(tester, 'qprac-option-q1-b');
      await tapKey(tester, 'qprac-check');
      expect(find.text(l10nZh.studyWrong), findsOneWidget);
      expect(find.text(l10nZh.studyCorrectOption), findsOneWidget);
      await tapKey(tester, 'qprac-next');
      // No key: not scored.
      await tapKey(tester, 'qprac-option-q2-a');
      await tapKey(tester, 'qprac-check');
      expect(find.text(l10nZh.qsetUnscored), findsOneWidget);
      await tapKey(tester, 'qprac-next');
      // Accepted answers, whatever the case.
      await tester.enterText(find.byKey(const ValueKey('qprac-text')), ' TAIPEI ');
      await tester.pump();
      await tapKey(tester, 'qprac-check');
      expect(find.text(l10nZh.studyRight), findsOneWidget);
      await tapKey(tester, 'qprac-next');
      // No accepted answers: judged by the person.
      await tester.enterText(find.byKey(const ValueKey('qprac-text')), '很好');
      await tester.pump();
      await tapKey(tester, 'qprac-check');
      expect(api.requests.length, before);
      await tapKey(tester, 'qprac-was-right');
      expect(find.text(l10nZh.qsetResult(2, 3)), findsOneWidget);
      expect(find.text(l10nZh.qsetSaved), findsOneWidget);
      expect(api.requests.length, before + 1);
      expect(b.progress.keys, {'q1', 'q3', 'q4'});
      expect((b.progress['q1']! as Map)['wrong_count'], 2);
      // Back on the set, the results show without another read, and nothing more is sent.
      await tapKey(tester, 'qprac-done');
      expect(find.byKey(const ValueKey('qset-practice-wrong')), findsOneWidget);
      expect(find.textContaining('上次答錯'), findsOneWidget);
      expect(api.requests.length, before + 1);
    });

    testWidgets('leaving half way sends what was answered, once', (tester) async {
      final b = SetBackend();
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1/practice');
      await tapKey(tester, 'qprac-option-q1-a');
      await tapKey(tester, 'qprac-check');
      expect(api.calls('PUT', saves), isEmpty);
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(api.calls('PUT', saves), hasLength(1));
      expect(b.progress.keys, {'q1'});
      expect(find.textContaining('上次答對'), findsOneWidget);
    });

    testWidgets('a round started while the last one is still being saved keeps both results', (tester) async {
      final b = SetBackend()..hold = Completer<void>();
      final held = b.hold!;
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      final c = await bootApp(tester, api, location: '/questions/s1/practice');
      await tapKey(tester, 'qprac-option-q1-b');
      await tapKey(tester, 'qprac-check');
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qset-practice-wrong')), findsOneWidget);
      c.read(routerProvider).go('/questions/s1/practice');
      await tester.pumpAndSettle();
      await tapKey(tester, 'qprac-skip');
      await tapKey(tester, 'qprac-skip');
      await tester.enterText(find.byKey(const ValueKey('qprac-text')), '台北');
      await tester.pump();
      await tapKey(tester, 'qprac-check');
      held.complete();
      await tester.pumpAndSettle();
      await tapKey(tester, 'qprac-end');
      expect(api.calls('PUT', saves), hasLength(2));
      expect(b.progress.keys, {'q1', 'q3'});
    });

    testWidgets('only the missed ones, with none missed, says so', (tester) async {
      final api = await signedInApi({...courseRoutes(), ...SetBackend().routes()});
      await bootApp(tester, api, location: '/questions/s1/practice?only=wrong');
      expect(find.text(l10nZh.qsetNoneMissed), findsOneWidget);
    });

    testWidgets('leaving without an answer sends nothing', (tester) async {
      final api = await signedInApi({...courseRoutes(), ...SetBackend().routes()});
      await bootApp(tester, api, location: '/questions/s1/practice');
      await tapKey(tester, 'qprac-skip');
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(api.calls('PUT', saves), isEmpty);
    });

    testWidgets('results that cannot be saved wait for a tap, not a timer; a second round builds on them', (tester) async {
      final b = SetBackend(items: [choice('q1', '第一題')])..saveStatus = 503;
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1/practice');
      await tapKey(tester, 'qprac-option-q1-b');
      await tapKey(tester, 'qprac-check');
      await tapKey(tester, 'qprac-next');
      await tester.pump(const Duration(minutes: 2));
      expect(api.calls('PUT', saves), hasLength(1));
      expect(find.text(l10nZh.qsetSaveFailed), findsOneWidget);
      b.saveStatus = 204;
      await tapKey(tester, 'qprac-again');
      await tapKey(tester, 'qprac-option-q1-b');
      await tapKey(tester, 'qprac-check');
      await tapKey(tester, 'qprac-next');
      expect(api.calls('PUT', saves), hasLength(2));
      expect((b.progress['q1']! as Map)['wrong_count'], 2);
      // Both rounds arrive, the failed one too.
      expect(b.history.map((r) => (r['scored'], r['right'], r['only_wrong'])), [(1, 0, false), (1, 0, true)]);
    });
  });

  group('add to a course', () {
    testWidgets('course, chapter and state; says when text answers stayed behind; links to the bank', (tester) async {
      Map<String, dynamic>? sent;
      final keys = <Object?>[];
      final api = await signedInApi({
        ...courseRoutes(
          list: [
            courseSummary('c1', '微積分'),
            courseSummary('c2', '物理', role: 'student'),
          ],
        ),
        ...SetBackend().routes(),
        'GET /courses/c1/folders': (o) async => json({
          'results': [
            {'id': 'f1', 'name': '第一章', 'sort': 0},
          ],
        }),
        'POST /me/question-sets/s1/add-to-course': (o) async {
          sent = bodyOf(o);
          keys.add(o.headers['Idempotency-Key']);
          return const FakeResponse(201, {'created': 3, 'activity_ids': <Object>[], 'status': 'ready', 'text_keys_dropped': 1});
        },
      });
      final c = await bootApp(tester, api, location: '/questions/s1');
      await tapKey(tester, 'qset-choose');
      for (final id in ['q1', 'q2', 'q3']) {
        await tapKey(tester, 'qset-pick-$id');
      }
      expect(api.calls('GET', '/courses/c1/folders'), isEmpty);
      await tapKey(tester, 'qset-add-to-course');
      await tapKey(tester, 'qadd-course');
      expect(find.text('物理'), findsNothing);
      await tester.tap(find.textContaining('微積分').last);
      await tester.pumpAndSettle();
      await tapKey(tester, 'qadd-submit');
      expect(sent, {
        'course_id': 'c1',
        'item_ids': ['q1', 'q2', 'q3'],
        'status': 'ready',
      });
      expect(keys.single, isNotNull);
      expect(find.byKey(const ValueKey('qadd-keys-dropped')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('qadd-open-bank')));
      await pumpFrames(tester, 20);
      expect(currentPath(c), '/courses/c1/activities');
    });

    testWidgets('people who teach no course are not offered it', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(list: [courseSummary('c2', '物理', role: 'student')]),
        ...SetBackend().routes(),
      }, me: meJson(role: 'student'));
      await bootApp(tester, api, location: '/questions/s1');
      expect(find.byKey(const ValueKey('qset-choose')), findsNothing);
    });
  });

  group('sharing', () {
    final link = '/shared-questions?key=$shareA';

    testWidgets('the owner turns the link on, copies it, replaces it and turns it off', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final b = SetBackend();
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1');
      expect(find.text(l10nZh.qsetShare), findsOneWidget);
      await tapKey(tester, 'qset-share');
      expect(find.text(l10nZh.qsetShareCopies), findsOneWidget);
      expect(find.byType(ProjectorQr), findsNothing);
      await tapKey(tester, 'qset-share-start');
      expect(tester.widget<ProjectorQr>(find.byType(ProjectorQr)).data, endsWith(link));
      await tapKey(tester, 'qset-share-copy');
      expect(copied.single, endsWith(link));

      await tapKey(tester, 'qset-share-renew');
      expect(find.text(l10nZh.qsetShareRenewConfirm), findsOneWidget);
      expect(b.shareToken, shareA);
      await tester.tap(find.text(l10nZh.confirm).last);
      await tester.pumpAndSettle();
      expect(tester.widget<ProjectorQr>(find.byType(ProjectorQr)).data, endsWith(shareB));

      await tapKey(tester, 'qset-share-stop');
      await tester.tap(find.text(l10nZh.qsetShareStop).last);
      await tester.pumpAndSettle();
      expect(b.shareToken, isNull);
      expect(find.byType(ProjectorQr), findsNothing);
      expect(find.byKey(const ValueKey('qset-share-start')), findsOneWidget);
      expect(api.requests.where((r) => r.uri.toString().contains(shareA)), isEmpty);
    });

    testWidgets('a link shows the questions without answers, and saves one copy however often it is tried', (tester) async {
      var fail = true;
      final keys = <Object?>[];
      final b = SetBackend();
      final api = await signedInApi({
        ...courseRoutes(),
        ...b.routes(),
        'POST /shared-question-sets/open': (o) async =>
            bodyOf(o)['token'] == shareA ? json(sharedSet()) : FakeResponse.error(404, 'qset.errShareNotFound'),
        'POST /shared-question-sets/save': (o) async {
          keys.add(o.headers['Idempotency-Key']);
          if (fail) return FakeResponse.error(409, 'qset.errTooMany');
          return json(meta('s1', '期中複習'), 201);
        },
      });
      final c = await bootApp(tester, api, location: link);
      expect(find.text('消費者行為重點'), findsOneWidget);
      expect(find.textContaining('林同學'), findsOneWidget);
      expect(find.textContaining('推廣'), findsOneWidget);
      expect(find.text(l10nZh.sharedSetHint), findsOneWidget);
      // Short questions fill the column like the card above them.
      double wide(String key) => tester.getSize(find.byKey(ValueKey(key))).width;
      expect(wide('shared-item-x2'), 390 - 32);
      await tapKey(tester, 'shared-set-save');
      expect(currentPath(c), link);
      fail = false;
      await tapKey(tester, 'shared-set-save');
      expect(currentPath(c), '/questions/s1');
      expect(keys, hasLength(2));
      expect(keys.first, isNotNull);
      expect(keys.toSet(), hasLength(1));
      expect(api.requests.where((r) => r.uri.toString().contains(shareA)), isEmpty);
    });

    testWidgets('the own link opens the set itself; a dead one says so, with a way back', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(),
        ...SetBackend().routes(),
        'POST /shared-question-sets/open': (o) async =>
            bodyOf(o)['token'] == shareA ? json({'mine': true, 'id': 's1'}) : FakeResponse.error(404, 'qset.errShareNotFound'),
      });
      final c = await bootApp(tester, api, location: link);
      expect(currentPath(c), '/questions/s1');
      c.read(routerProvider).go('/shared-questions?key=$shareB');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('shared-set-gone')), findsOneWidget);
      expect(find.byKey(const ValueKey('shared-set-menu')), findsNothing);
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/questions?tab=sets');
      // Without a key there is nothing to show either.
      c.read(routerProvider).go('/shared-questions');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('shared-set-gone')), findsOneWidget);
    });

    testWidgets('a shared set can be reported, by its id', (tester) async {
      Map<String, dynamic>? sent;
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /shared-question-sets/open': (o) async => json(sharedSet()),
        'POST /reports': (o) async {
          sent = bodyOf(o);
          return json({'id': 'r1'}, 201);
        },
      });
      await bootApp(tester, api, location: link);
      await tapKey(tester, 'shared-set-menu');
      await tapKey(tester, 'shared-set-report');
      expect(find.text(l10nZh.safetyReportSet), findsOneWidget);
      expect(find.text(l10nZh.safetyReportUserHint), findsOneWidget);
      await tapKey(tester, 'report-reason-${ReportReason.values.first.name}');
      await tapKey(tester, 'report-send');
      expect(sent, allOf(containsPair('kind', 'question_set'), containsPair('target_id', 's9')));
    });
  });

  testWidgets('blocking the person who shared a set ends the page', (tester) async {
    var blocked = false;
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /shared-question-sets/open': (o) async => blocked ? FakeResponse.error(404, 'qset.errShareNotFound') : json(sharedSet()),
      'POST /me/blocks': (o) async {
        blocked = bodyOf(o)['user_id'] == 'u9';
        return const FakeResponse(204);
      },
    });
    await bootApp(tester, api, location: '/shared-questions?key=$shareA');
    await tapKey(tester, 'shared-set-menu');
    await tapKey(tester, 'shared-set-block');
    await tester.tap(find.text(l10nZh.safetyBlock).last);
    await tester.pumpAndSettle();
    expect(blocked, isTrue);
    expect(find.byKey(const ValueKey('shared-set-gone')), findsOneWidget);
  });

  group('layout', () {
    for (final lang in ['zhTw', 'en']) {
      for (final (size, scale) in [
        (const Size(320, 640), 1.0),
        (const Size(320, 640), 2.0),
        (const Size(800, 1000), 1.0),
        (const Size(1280, 900), 1.0),
      ]) {
        for (final dark in [false, true]) {
          testWidgets('no overflow: $lang, ${size.width.toInt()} px, text x$scale, ${dark ? 'dark' : 'light'}', (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
            addTearDown(tester.platformDispatcher.clearAllTestValues);
            final b = SetBackend(
              progress: {
                'q1': {'last_correct': false, 'wrong_count': 1, 'at': 5},
              },
            );
            final api = await signedInApi({
              ...courseRoutes(list: [courseSummary('c1', '微積分')]),
              ...b.routes(),
              'POST /shared-question-sets/open': (o) async => bodyOf(o)['token'] == shareB
                  ? FakeResponse.error(404, 'qset.errShareNotFound')
                  : json(sharedSet(title: '行銷管理期中考複習：消費者行為與品牌定位（自行整理的完整版本）')),
            });
            final c = await bootApp(tester, api, size: size);
            await c.read(languageProvider.notifier).set(lang == 'en' ? LanguagePref.en : LanguagePref.zhTw);
            for (final path in [
              '/questions?tab=review',
              '/questions?tab=sets',
              '/questions/import',
              '/questions/s1',
              '/questions/s1?select=all',
              '/questions/s1/edit?item=q1',
              '/questions/s1/edit?item=q3',
              '/questions/s1/edit',
              '/questions/s1/practice',
              '/shared-questions?key=$shareA',
              '/shared-questions?key=$shareB',
              '/me',
            ]) {
              c.read(routerProvider).go('/home');
              await tester.pumpAndSettle();
              c.read(routerProvider).go(path);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull, reason: path);
            }
            expect(find.text(lang == 'en' ? 'Account' : '帳號'), findsWidgets);
            c.read(routerProvider).go('/questions/s1');
            await tester.pumpAndSettle();
            await tapKey(tester, 'qset-share');
            expect(tester.takeException(), isNull, reason: 'share dialog, off');
            await tapKey(tester, 'qset-share-start');
            expect(find.byType(ProjectorQr), findsOneWidget);
            expect(tester.takeException(), isNull, reason: 'share dialog, on');
          });
        }
      }
    }
  });
}
