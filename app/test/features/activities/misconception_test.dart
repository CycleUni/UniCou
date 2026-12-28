import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../a11y/accessibility_test.dart' show expectAccessible;
import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../stats/item_analysis_test.dart' show analysisJson, item, option, page, staff;
import 'editor_test.dart' show fillChoice, staffApi, tapKey;

void main() {
  test('a tag survives the round trip, and none is sent when there is none', () {
    final tagged = ActivityOption.fromJson({'label': 'A', 'is_correct': false, 'misconception': '把重量當質量'});
    expect(tagged.toInput()['misconception'], '把重量當質量');
    expect(ActivityOption.fromJson({'label': 'B', 'misconception': null}).toInput().containsKey('misconception'), isFalse);
  });

  testWidgets('editor: the tag fields are folded away, offered for wrong options only, and saved', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(activityJson(), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 2000));
    await fillChoice(tester);
    await tapKey(tester, 'opt-correct-0');
    expect(find.byKey(const ValueKey('opt-misconception-1')), findsNothing);
    await tapKey(tester, 'act-misconceptions');
    expect(find.byKey(const ValueKey('opt-misconception-0')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('opt-misconception-1')), '  進位算錯  ');
    await tapKey(tester, 'act-save');
    expect(((sent!['items'] as List).single as Map)['options'], [
      {'label': '2', 'is_correct': true},
      {'label': '3', 'is_correct': false, 'misconception': '進位算錯'},
    ]);
  });

  testWidgets('a played question: only the tags can be typed, and they are saved by their own call', (tester) async {
    final played = activityJson(status: 'closed');
    final item = (played['items'] as List).first as Map<String, dynamic>;
    final options = (item['options'] as List).cast<Map<String, dynamic>>();
    options[0]['is_correct'] = true;
    options[1]['is_correct'] = false;
    options[1]['misconception'] = '舊標籤';
    final calls = <String>[];
    Map<String, dynamic>? tags;
    Map<String, dynamic>? rest;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(played),
      'PUT /activities/q1/misconceptions': (o) async {
        calls.add('tags');
        tags = bodyOf(o);
        return json({...played, 'rev': 8});
      },
      'PUT /activities/q1': (o) async {
        calls.add('rest');
        rest = bodyOf(o);
        return json({...played, 'rev': 9});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2000));
    bool enabled(String key) => tester.widget<UTextField>(find.byKey(ValueKey(key))).enabled ?? true;
    expect(enabled('act-prompt'), isFalse);
    expect(enabled('opt-1'), isFalse);
    expect(enabled('opt-misconception-1'), isTrue);

    await tester.enterText(find.byKey(const ValueKey('opt-misconception-1')), ' 進位算錯 ');
    await tapKey(tester, 'act-save');
    expect(calls, ['tags', 'rest']);
    expect(tags, {
      'rev': played['rev'],
      'options': [
        {'option_id': options[1]['id'], 'misconception': '進位算錯'},
      ],
    });
    expect(rest!['rev'], 8);
    expect(rest!.containsKey('items'), isFalse);
  });

  testWidgets('a played question: a refused tag is explained under its own field', (tester) async {
    final played = activityJson(status: 'closed');
    final options = (((played['items'] as List).first as Map)['options'] as List).cast<Map<String, dynamic>>();
    options[0]['is_correct'] = true;
    options[1]['is_correct'] = false;
    options[1]['misconception'] = '舊標籤';
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(played),
      'PUT /activities/q1/misconceptions': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'options.0.misconception': 'activities.validation.misconceptionInvalid'},
        },
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2000));
    await tester.enterText(find.byKey(const ValueKey('opt-misconception-1')), '新標籤');
    await tapKey(tester, 'act-save');
    expect(tester.widget<UTextField>(find.byKey(const ValueKey('opt-misconception-1'))).error, isNotNull);
    expect(api.calls('PUT', '/activities/q1'), isEmpty);
  });

  testWidgets('check-up: the three most common misconceptions and their questions', (tester) async {
    final api = await staff(
      (o) async => json({
        ...analysisJson(),
        'misconception_status': 'ok',
        'misconceptions': [
          for (final (label, n) in [('甲觀念', 12), ('乙觀念', 8), ('丙觀念', 5), ('丁觀念', 1)])
            {
              'label': label,
              'count': n,
              'respondent_count': 20,
              'share': n / 20,
              'items': [
                {'item_id': 'miskey', 'count': n},
                {'item_id': 'fine', 'count': 1},
              ],
            },
        ],
      }),
    );
    final handle = tester.ensureSemantics();
    await bootApp(tester, api, location: page, size: const Size(390, 3000));
    expect(find.text('全班最常見的迷思概念'), findsOneWidget);
    expect(find.text('1. 甲觀念'), findsOneWidget);
    expect(find.text('3. 丙觀念'), findsOneWidget);
    expect(find.textContaining('丁觀念'), findsNothing);
    expect(find.text('12 人（60%）選擇此類答案，共 20 人作答'), findsOneWidget);
    expect(find.text('出現在第 1 題、第 3 題'), findsNWidgets(3));
    await expectAccessible(tester);
    handle.dispose();
  });

  testWidgets('check-up: too few answers says so; nothing tagged shows nothing', (tester) async {
    var status = 'insufficient_data';
    final api = await staff((o) async => json({...analysisJson(), 'misconception_status': status, 'misconceptions': <Object>[]}));
    await bootApp(tester, api, location: page, size: const Size(900, 3000));
    expect(find.textContaining('作答人數未達 10 人'), findsOneWidget);
    status = 'none';
    await tester.tap(find.byKey(const ValueKey('analysis-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('analysis-misconceptions')), findsNothing);
  });

  testWidgets('wrong answers: one pile means teach again, an even spread means review the basics; plain words', (tester) async {
    final four = [
      option('o1', '甲', correct: true, count: 5),
      {...option('o2', '乙', count: 12), 'misconception': '把重量當質量'},
      option('o3', '丙', count: 2),
      option('o4', '丁', count: 1),
    ];
    final api = await staff(
      (o) async => json({
        ...analysisJson(),
        'items': [
          {
            ...item('a', options: four),
            'wrong_pattern': {'kind': 'concentrated', 'wrong_count': 15, 'top_option_id': 'o2', 'top_share': 0.8},
          },
          {
            ...item('b'),
            'wrong_pattern': {'kind': 'scattered', 'wrong_count': 15, 'top_option_id': null, 'top_share': 0.4},
          },
          {
            ...item('c'),
            'wrong_pattern': {'kind': 'insufficient_data', 'wrong_count': 3, 'top_option_id': null, 'top_share': null},
          },
          {
            ...item('d'),
            'wrong_pattern': {'kind': 'mixed', 'wrong_count': 15, 'top_option_id': null, 'top_share': 0.6},
          },
        ],
      }),
    );
    await bootApp(tester, api, location: page, size: const Size(900, 3000));
    expect(find.text('錯誤集中：建議重新講解'), findsOneWidget);
    expect(find.textContaining('80% 選擇相同答案「乙」'), findsOneWidget);
    expect(find.text('迷思概念：把重量當質量'), findsOneWidget);
    expect(find.text('錯誤分散：建議先複習基礎'), findsOneWidget);
    expect(find.byKey(const ValueKey('analysis-wrong-c')), findsNothing);
    expect(find.byKey(const ValueKey('analysis-wrong-d')), findsNothing);
    expect(find.textContaining('熵'), findsNothing);
  });
}
