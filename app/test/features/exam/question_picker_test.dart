import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_fixtures.dart';

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('add questions from another course into a new exam: source, chapter, preview, pick, points (T-EXAM-08)', (tester) async {
    Map<String, dynamic>? picked;
    Map<String, dynamic>? created;
    String? listedFolder;
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /courses/c1/question-sources': (o) async => json({
        'results': [
          {'id': 'c2', 'title': '線性代數', 'semester': '114-1', 'archived': true},
        ],
      }),
      'GET /courses/c2/folders': (o) async => json({
        'results': [
          {'id': 'f9', 'name': '第三章', 'sort': 0},
        ],
      }),
      'GET /courses/c2/activities': (o) async {
        listedFolder = o.queryParameters['folder'] as String?;
        return json({
          'results': [activityRow(id: 'a1', title: '舊考卷')],
          'next_cursor': null,
        });
      },
      'GET /activities/a1': (o) async => json(
        examJson(
          status: 'closed',
          items: [
            examItem('s1', prompt: '矩陣的秩？', points: 2),
            {...examItem('s2', type: 'text', prompt: '首都？', points: 3), 'correct_text': 'Taipei'},
          ],
        )..['id'] = 'a1',
      ),
      'POST /courses/c1/question-picks': (o) async {
        picked = bodyOf(o);
        return json({
          'items': [
            {
              ...examItem('x', type: 'text', prompt: '首都？', points: 3),
              'id': null,
              'correct_text': 'Taipei',
              'media_file_id': 'copied-file',
              'source': {'course_id': 'c2', 'activity_id': 'a1', 'item_id': 's2'},
            },
          ],
          'files_copied': 1,
        });
      },
      'POST /courses/c1/activities': (o) async {
        created = bodyOf(o);
        return json(examJson(status: 'ready'), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1800));
    await tester.tap(find.text('考卷'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'exam-pick-other');
    expect(find.text('從其他課程加入題目'), findsWidgets);

    await tapKey(tester, 'pick-source');
    await tester.tap(find.text('線性代數 · 114-1 · 已封存').last);
    await tester.pumpAndSettle();
    expect(find.text('舊考卷'), findsOneWidget);
    await tapKey(tester, 'pick-folder');
    await tester.tap(find.text('第三章').last);
    await tester.pumpAndSettle();
    expect(listedFolder, 'f9');

    // Open the question: its items with a preview (key, points).
    await tester.tap(find.text('舊考卷'));
    await tester.pumpAndSettle();
    expect(find.text('正確答案：Taipei'), findsOneWidget);
    await tapKey(tester, 'pick-item-s2');
    expect(find.text('已選 1 題（最多 100 題）'), findsOneWidget);
    await tapKey(tester, 'pick-submit');
    expect(picked, {
      'source_course_id': 'c2',
      'item_ids': ['s2'],
    });

    // The blank first item was replaced by the picked one; points stay editable.
    expect(find.byKey(const ValueKey('item1-act-prompt')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('act-prompt')), matching: find.text('首都？')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('exam-points')), '4.5');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('act-title')));
    await tester.enterText(find.byKey(const ValueKey('act-title')), '期中考');
    await tapKey(tester, 'act-save');
    final item = (created!['items'] as List).single as Map;
    expect(item, containsPair('points', 4.5));
    expect(item, containsPair('correct_text', 'Taipei'));
    expect(item, containsPair('media_file_id', 'copied-file'));
  });

  testWidgets('no eligible course says so', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /courses/c1/question-sources': (o) async => json({'results': <Object>[]}),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1800));
    await tester.tap(find.text('考卷'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'exam-pick-other');
    expect(find.byKey(const ValueKey('pick-no-sources')), findsOneWidget);
  });
}
