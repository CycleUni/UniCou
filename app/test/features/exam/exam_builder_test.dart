import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/exam/exam_models.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_fixtures.dart';

final _pdf = Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x37, ...List.filled(200, 1)]);

final pickPdf = filePickerFnProvider.overrideWithValue(
  (source, {imagesOnly = false}) async => PickedFile(
    file: XFile.fromData(_pdf, name: 'ans.pdf'),
    name: 'ans.pdf',
    size: _pdf.length,
  ),
);

Future<FakeApi> staffApi(Routes extra) => signedInApi({...activityRoutes(), ...extra});

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  // A toast gets out of the button's way once the page stands still.
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<void> typeIn(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.pump();
}

void main() {
  group('scores', () {
    test('format: up to two decimals, no trailing zeros', () {
      expect(formatScore(10), '10');
      expect(formatScore(7.5), '7.5');
      expect(formatScore(3.25), '3.25');
      expect(formatScore(null), '–');
    });

    test('parse: empty, number, range, precision, above points', () {
      expect(parseScore('  ').value, isNull);
      expect(parseScore('2.5').value, 2.5);
      expect(parseScore('abc').error, 'exam.validation.scoreNumber');
      expect(parseScore('1001').error, 'exam.validation.scoreRange');
      expect(parseScore('1.234').error, 'exam.validation.scorePrecision');
      expect(parseScore('6', max: 5).error, 'exam.validation.scoreAbovePoints');
    });
  });

  testWidgets('build an exam: points with decimals, explanation PDF, shuffling, per-option scoring (T-EXAM-01～04)', (tester) async {
    Map<String, dynamic>? sent;
    final tickets = <Map<String, dynamic>>[];
    final api = await staffApi({
      'POST /uploads': (o) async {
        tickets.add(bodyOf(o));
        return json({'file_id': 'x1', 'upload_url': '/api/v1/uploads/x1', 'upload_token': 'tok', 'expires_in': 900, 'max_bytes': 1}, 201);
      },
      'PUT /uploads/x1': (o) async => json({'file_id': 'x1', 'size': 1}, 201),
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(examJson(status: 'ready'), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1800), extra: [pickPdf]);
    await tester.tap(find.text('考卷'));
    await tester.pumpAndSettle();
    // Exams are named and individual: no anonymity / group switches.
    expect(find.byKey(const ValueKey('act-anonymous')), findsNothing);
    expect(find.byKey(const ValueKey('act-group')), findsNothing);
    expect(find.byKey(const ValueKey('exam-named')), findsOneWidget);

    await tester.tap(find.descendant(of: find.byKey(const ValueKey('act-type')), matching: find.text('多選題')));
    await tester.pumpAndSettle();
    await typeIn(tester, 'act-prompt', '哪些是質數？');
    await typeIn(tester, 'opt-0', '2');
    await typeIn(tester, 'opt-1', '4');
    await tapKey(tester, 'opt-correct-0');
    await typeIn(tester, 'exam-points', '2.555');
    expect(find.text('最多兩位小數'), findsOneWidget);
    await typeIn(tester, 'exam-points', '2.5');
    expect(find.text('最多兩位小數'), findsNothing);
    await tapKey(tester, 'explanation-pick');
    expect(tickets.single['purpose'], 'explanation');

    await tapKey(tester, 'item-add');
    await tester.ensureVisible(find.byKey(const ValueKey('item1-act-type')));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('item1-act-type')), matching: find.text('問答題')));
    await tester.pumpAndSettle();
    await typeIn(tester, 'item1-act-prompt', '說明理由');
    await typeIn(tester, 'item1-exam-points', '7.5');
    expect(find.text('滿分 10'), findsOneWidget);

    await tapKey(tester, 'exam-shuffle-items');
    // T-EXAM-11: proctoring is off until turned on.
    expect(tester.widget<USwitchRow>(find.byKey(const ValueKey('exam-monitor-setting'))).value, isFalse);
    // The Web full-screen option shows only with the monitor on, and is off until turned on (SDD §22.28).
    expect(find.byKey(const ValueKey('exam-monitor-fullscreen-setting')), findsNothing);
    await tapKey(tester, 'exam-monitor-setting');
    expect(tester.widget<USwitchRow>(find.byKey(const ValueKey('exam-monitor-fullscreen-setting'))).value, isFalse);
    // The cover and the watermark come on with the monitor, with no switch here.
    expect(find.text('失去焦點時遮住題目'), findsNothing);
    expect(find.text('浮水印'), findsNothing);
    await tapKey(tester, 'exam-monitor-fullscreen-setting');
    expect(find.byKey(const ValueKey('exam-monitor-help')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('exam-multi-scoring')));
    await tester.tap(find.text('各選項獨立計分'));
    await tester.pumpAndSettle();
    await typeIn(tester, 'act-title', '第一次小考');
    await tapKey(tester, 'act-save');

    expect(sent!['kind'], 'exam');
    expect(sent!['anonymous'], false);
    expect(sent!.containsKey('answer_mode'), isFalse);
    expect(sent!['exam'], {
      'shuffle_items': true,
      'shuffle_options': false,
      'multi_scoring': 'per_option',
      'monitor': true,
      'monitor_fullscreen': true,
      'cover_on_blur': true,
      'watermark': true,
      'page_size': null,
      'review': 'full',
      'timing': 'personal',
      'latest_end_at': null,
      'score_on_submit': false,
      'draw_groups': <Object>[],
    });
    expect(sent!['items'], [
      {
        'type': 'multi',
        'prompt': '哪些是質數？',
        'options': [
          {'label': '2', 'is_correct': true},
          {'label': '4', 'is_correct': false},
        ],
        'points': 2.5,
        'explanation_file_id': 'x1',
        'section': null,
      },
      {'type': 'text', 'prompt': '說明理由', 'options': <Object>[], 'points': 7.5, 'section': null},
    ]);
  });

  testWidgets('an exam without a title is not sent: its first question would become the title', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async {
        sent.add(bodyOf(o));
        return FakeResponse.error(400, 'common.errValidation', extra: {'fields': <String, String>{}});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1600));
    await tester.tap(find.text('考卷'));
    await tester.pumpAndSettle();
    await typeIn(tester, 'act-prompt', '1+1=?');
    await typeIn(tester, 'act-title', '   ');
    await tapKey(tester, 'act-save');
    await tapKey(tester, 'act-save-draft');
    expect(sent, isEmpty);
    expect(find.text('請輸入考卷標題'), findsOneWidget);

    await typeIn(tester, 'act-title', '小考');
    await tester.pumpAndSettle();
    expect(find.text('請輸入考卷標題'), findsNothing);
    await tapKey(tester, 'act-save');
    expect(sent.single['title'], '小考');
  });

  testWidgets('invalid points block saving; server field errors show under the item', (tester) async {
    var posts = 0;
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async {
        posts++;
        return FakeResponse.error(
          400,
          'common.errValidation',
          extra: {
            'fields': {'items.0.points': 'exam.validation.pointsRequired', 'items.0.options': 'exam.validation.keyRequired'},
          },
        );
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1600));
    await tester.tap(find.text('考卷'));
    await tester.pumpAndSettle();
    await typeIn(tester, 'act-prompt', '1+1=?');
    await typeIn(tester, 'opt-0', '2');
    await typeIn(tester, 'opt-1', '3');
    await typeIn(tester, 'act-title', '小考');
    await typeIn(tester, 'exam-points', '-1');
    await tapKey(tester, 'act-save');
    expect(posts, 0);
    await typeIn(tester, 'exam-points', '');
    await tapKey(tester, 'act-save');
    expect(posts, 1);
    expect(find.text('請設定配分'), findsOneWidget);
    expect(find.text('選擇題需設定正確答案才能自動計分'), findsOneWidget);
  });

  testWidgets('an existing exam loads its settings, points and explanation', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(
        examJson(
          status: 'ready',
          items: [
            examItem('i1', points: 3.25, explanation: 'e1'),
            examItem('i2', type: 'text', points: 6),
          ],
        ),
      ),
      'PUT /activities/q1': (o) async {
        sent = bodyOf(o);
        return json(examJson(status: 'ready'));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 1800));
    expect(find.text('滿分 9.25'), findsOneWidget);
    expect(tester.widget<USwitchRow>(find.byKey(const ValueKey('exam-shuffle-items'))).value, isTrue);
    expect(find.byKey(const ValueKey('explanation-remove')), findsOneWidget);
    await tapKey(tester, 'act-save');
    expect(sent!['exam'], {
      'shuffle_items': true,
      'shuffle_options': false,
      'multi_scoring': 'all_or_nothing',
      'monitor': false,
      'monitor_fullscreen': false,
      'cover_on_blur': false,
      'watermark': false,
      'page_size': null,
      'review': 'full',
      'timing': 'class',
      'latest_end_at': null,
      'score_on_submit': false,
      'draw_groups': <Object>[],
    });
    expect((sent!['items'] as List<dynamic>).first, containsPair('explanation_file_id', 'e1'));
    expect((sent!['items'] as List<dynamic>).first, containsPair('points', 3.25));
  });

  testWidgets('proctoring is fixed once the exam was opened: the switch is disabled with the reason (T-EXAM-11)', (tester) async {
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(
        examJson(
          status: 'closed',
          exam: const {'shuffle_items': false, 'shuffle_options': false, 'multi_scoring': 'all_or_nothing', 'monitor': true},
        ),
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 1800));
    final sw = tester.widget<USwitchRow>(find.byKey(const ValueKey('exam-monitor-setting')));
    expect(sw.value, isTrue);
    expect(sw.onChanged, isNull);
    expect(find.textContaining('無法變更作答監控設定'), findsOneWidget);
  });

  group('questions per page', () {
    final select = find.byKey(const ValueKey('exam-page-size'));
    final own = find.byKey(const ValueKey('exam-page-size-own'));

    Future<List<Object?>> open(WidgetTester tester, {Object? pageSize, String status = 'ready', FakeResponse? answer}) async {
      final sent = <Object?>[];
      final api = await staffApi({
        'GET /activities/q1': (o) async => json(examJson(status: status, exam: {'multi_scoring': 'all_or_nothing', 'page_size': pageSize})),
        'PUT /activities/q1': (o) async {
          final exam = bodyOf(o)['exam'] as Map<String, dynamic>;
          expect(exam.containsKey('page_size'), isTrue);
          sent.add(exam['page_size']);
          return answer ?? json(examJson(status: 'ready', exam: exam.cast()));
        },
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 1800));
      return sent;
    }

    Future<void> choose(WidgetTester tester, String label) async {
      await tester.ensureVisible(select);
      await tester.tap(select);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    testWidgets('each choice is saved; everything on one page is null', (tester) async {
      final sent = await open(tester);
      expect(find.descendant(of: select, matching: find.text('全部同一頁')), findsOneWidget);
      for (final n in ['1', '2', '5', '10', '全部同一頁']) {
        await choose(tester, n);
        await tapKey(tester, 'act-save');
      }
      expect(sent, [1, 2, 5, 10, null]);
    });

    testWidgets('a number of their own: 1 to 50, anything else is refused before it is sent', (tester) async {
      final sent = await open(tester);
      expect(own, findsNothing);
      await choose(tester, '自訂題數');
      for (final bad in ['0', '51', '']) {
        await tester.enterText(own, bad);
        await tester.pump();
        expect(find.text('每頁題數須為 1 至 50 的整數'), findsOneWidget, reason: bad);
        await tapKey(tester, 'act-save');
        await tester.pump(const Duration(seconds: 6));
      }
      expect(sent, isEmpty);
      await tester.enterText(own, '50');
      await tester.pump();
      expect(find.text('每頁題數須為 1 至 50 的整數'), findsNothing);
      await tapKey(tester, 'act-save');
      expect(sent, [50]);
    });

    testWidgets('a number of their own is shown when the exam is opened again', (tester) async {
      await open(tester, pageSize: 7);
      expect(find.descendant(of: own, matching: find.text('7')), findsOneWidget);
    });

    testWidgets('refused by the server: said at the field', (tester) async {
      await open(
        tester,
        answer: FakeResponse.error(
          400,
          'common.errValidation',
          extra: {
            'fields': {'exam.page_size': 'exam.validation.pageSize'},
          },
        ),
      );
      await tapKey(tester, 'act-save');
      expect(find.text('每頁題數須為 1 至 50 的整數'), findsOneWidget);
    });

    testWidgets('open or over: it can no longer be changed', (tester) async {
      await open(tester, pageSize: 7, status: 'closed');
      expect(tester.widget<USelect<int>>(select).onChanged, isNull);
      expect(tester.widget<UTextField>(own).enabled, isFalse);
    });
  });

  group('draw groups (T-EXAM-13)', () {
    Future<void> pickGroup(WidgetTester tester, String key, String label) async {
      await tapKey(tester, key);
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    UButton button(WidgetTester tester, String key) =>
        tester.widget<UButton>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(UButton), matchRoot: true));

    testWidgets('a group with different points blocks saving; the paper says how many items and points each student gets', (tester) async {
      Map<String, dynamic>? sent;
      final api = await staffApi({
        'GET /activities/q1': (o) async => json(
          examJson(
            status: 'ready',
            items: [
              examItem('i1', points: 5),
              examItem('i2', type: 'text', points: 5),
              examItem('i3', points: 3),
            ],
          ),
        ),
        'PUT /activities/q1': (o) async {
          sent = bodyOf(o);
          return json(examJson(status: 'ready'));
        },
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2400));
      expect(find.byKey(const ValueKey('item-draw-group')), findsNothing);
      await tapKey(tester, 'draw-group-add');
      // An empty group says why it cannot be saved.
      expect(find.byKey(const ValueKey('draw-group-0-error')), findsOneWidget);
      expect(button(tester, 'act-save').onPressed, isNull);

      await pickGroup(tester, 'item-draw-group', '抽題組 1');
      await pickGroup(tester, 'item2-item-draw-group', '抽題組 1');
      expect(find.text('同一抽題組的題目配分必須相同'), findsOneWidget);
      expect(button(tester, 'act-save').onPressed, isNull);

      await typeIn(tester, 'item2-exam-points', '5');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('draw-group-0-error')), findsNothing);
      expect(find.text('抽 1／2 題 · 每題 5 分'), findsOneWidget);
      expect(find.text('每人 2 題、總分 10 分'), findsOneWidget);
      // Drawing the whole group is allowed, with a note.
      await tapKey(tester, 'draw-group-0-plus');
      expect(find.byKey(const ValueKey('draw-group-0-whole')), findsOneWidget);
      expect(tester.widget<UIconButton>(find.byKey(const ValueKey('draw-group-0-plus'))).onPressed, isNull);
      await tapKey(tester, 'draw-group-0-minus');

      await tapKey(tester, 'act-save');
      expect((sent!['exam'] as Map)['draw_groups'], [
        {'key': 'g1', 'pick': 1},
      ]);
      final items = (sent!['items'] as List).cast<Map<String, dynamic>>();
      expect(items[0]['draw_group'], 'g1');
      expect(items[1].containsKey('draw_group'), isFalse);
      expect(items[2]['draw_group'], 'g1');
    });

    testWidgets('removing a group puts its items back to fixed', (tester) async {
      final api = await staffApi({
        'GET /activities/q1': (o) async => json(
          examJson(
            status: 'ready',
            items: [
              {...examItem('i1'), 'draw_group': 'g1'},
              {...examItem('i2'), 'draw_group': 'g1'},
            ],
            exam: const {
              'shuffle_items': false,
              'shuffle_options': false,
              'multi_scoring': 'all_or_nothing',
              'draw_groups': [
                {'key': 'g1', 'title': '基礎題', 'pick': 1},
              ],
            },
          ),
        ),
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2400));
      expect(find.text('每人 1 題、總分 5 分'), findsOneWidget);
      expect(find.text('基礎題'), findsWidgets);
      await tapKey(tester, 'draw-group-0-remove');
      expect(find.byKey(const ValueKey('draw-group-0')), findsNothing);
      expect(find.text('滿分 10'), findsOneWidget);
    });

    testWidgets('locked once the exam was played', (tester) async {
      final api = await staffApi({
        'GET /activities/q1': (o) async => json(
          examJson(
            status: 'closed',
            items: [
              {...examItem('i1'), 'draw_group': 'g1'},
              {...examItem('i2'), 'draw_group': 'g1'},
            ],
            exam: const {
              'shuffle_items': false,
              'shuffle_options': false,
              'multi_scoring': 'all_or_nothing',
              'draw_groups': [
                {'key': 'g1', 'pick': 1},
              ],
            },
          ),
        ),
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2400));
      expect(button(tester, 'draw-group-add').onPressed, isNull);
      expect(tester.widget<UIconButton>(find.byKey(const ValueKey('draw-group-0-remove'))).onPressed, isNull);
      expect(tester.widget<UIconButton>(find.byKey(const ValueKey('draw-group-0-plus'))).onPressed, isNull);
    });
  });
}
