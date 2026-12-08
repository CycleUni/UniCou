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
    expect(find.text('總分 10'), findsOneWidget);

    await tapKey(tester, 'exam-shuffle-items');
    // T-EXAM-11: proctoring is off until turned on.
    expect(tester.widget<USwitchRow>(find.byKey(const ValueKey('exam-monitor-setting'))).value, isFalse);
    await tapKey(tester, 'exam-monitor-setting');
    await tester.ensureVisible(find.byKey(const ValueKey('exam-multi-scoring')));
    await tester.tap(find.text('各選項獨立計分'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'act-save');

    expect(sent!['kind'], 'exam');
    expect(sent!['anonymous'], false);
    expect(sent!.containsKey('answer_mode'), isFalse);
    expect(sent!['exam'], {
      'shuffle_items': true,
      'shuffle_options': false,
      'multi_scoring': 'per_option',
      'monitor': true,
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
      },
      {'type': 'text', 'prompt': '說明理由', 'options': <Object>[], 'points': 7.5},
    ]);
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
    await typeIn(tester, 'exam-points', '-1');
    await tapKey(tester, 'act-save');
    expect(posts, 0);
    await typeIn(tester, 'exam-points', '');
    await tapKey(tester, 'act-save');
    expect(posts, 1);
    expect(find.text('請設定配分'), findsOneWidget);
    expect(find.text('選擇題需設定正解才能自動計分'), findsOneWidget);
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
    expect(find.text('總分 9.25'), findsOneWidget);
    expect(tester.widget<USwitchRow>(find.byKey(const ValueKey('exam-shuffle-items'))).value, isTrue);
    expect(find.byKey(const ValueKey('explanation-remove')), findsOneWidget);
    await tapKey(tester, 'act-save');
    expect(sent!['exam'], {
      'shuffle_items': true,
      'shuffle_options': false,
      'multi_scoring': 'all_or_nothing',
      'monitor': false,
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
    expect(find.textContaining('作答監控設定不能變更'), findsOneWidget);
  });
}
