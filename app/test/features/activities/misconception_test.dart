import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/activity_models.dart';

import '../../a11y/accessibility_test.dart' show expectAccessible;
import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../stats/item_analysis_test.dart' show analysisJson, page, staff;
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
    expect(find.text('12 人（60%）選了這類答案，共 20 人作答'), findsOneWidget);
    expect(find.text('出現在第 1 題、第 3 題'), findsNWidgets(3));
    await expectAccessible(tester);
    handle.dispose();
  });

  testWidgets('check-up: too few answers says so; nothing tagged shows nothing', (tester) async {
    var status = 'insufficient_data';
    final api = await staff((o) async => json({...analysisJson(), 'misconception_status': status, 'misconceptions': <Object>[]}));
    await bootApp(tester, api, location: page, size: const Size(900, 3000));
    expect(find.textContaining('作答不到 10 人'), findsOneWidget);
    status = 'none';
    await tester.tap(find.byKey(const ValueKey('analysis-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('analysis-misconceptions')), findsNothing);
  });
}
