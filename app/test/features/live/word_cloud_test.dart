import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/live/word_cloud.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  group('WordCloudTerms', () {
    test('a short answer with no spaces counts as one term, as typed', () {
      expect(WordCloudTerms.of(' 機器學習！'), {'機器學習'});
      expect(WordCloudTerms.of('Python'), {'python'});
    });

    test('longer Chinese is cut into bigrams, skipping pairs with a particle', () {
      final terms = WordCloudTerms.of('我覺得機器學習的應用很有趣');
      expect(terms, containsAll(['覺得', '機器', '學習', '應用', '有趣']));
      for (final noise in ['我覺', '習的', '的應', '用很', '很有']) {
        expect(terms, isNot(contains(noise)));
      }
    });

    test('Latin words are taken whole, minus stop words and single letters, beside Chinese bigrams', () {
      expect(WordCloudTerms.of('I think AI is the future of 人工智慧'), {'think', 'ai', 'future', '人工', '工智', '智慧'});
    });

    test('each answer counts a term once; the most used terms come first, ties alphabetical', () {
      final terms = WordCloudTerms.count(['好玩 好玩 好玩 真的', '好玩', '有趣', '有趣', '困難']);
      expect(terms.take(3).toList(), const [CloudTerm('好玩', 2), CloudTerm('有趣', 2), CloudTerm('困難', 1)]);
      expect(WordCloudTerms.count(['  ', '!!!']), isEmpty);
      expect(WordCloudTerms.count([for (var i = 0; i < 60; i++) 'w$i'], max: 10), hasLength(10));
    });

    test('font size scales with use; the biggest terms sit in the middle', () {
      expect(WordCloud.sizeFor(1, 1, 5, 10, 50), 10);
      expect(WordCloud.sizeFor(5, 1, 5, 10, 50), 50);
      expect(WordCloud.sizeFor(3, 3, 3, 10, 50), 30);
      const ranked = [CloudTerm('a', 5), CloudTerm('b', 4), CloudTerm('c', 3), CloudTerm('d', 2), CloudTerm('e', 1)];
      expect(WordCloud.arrange(ranked).map((t) => t.text), ['d', 'b', 'a', 'c', 'e']);
    });
  });

  testWidgets('WordCloud draws the most used term largest', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: WordCloud(terms: [CloudTerm('有趣', 3), CloudTerm('困難', 1)], minSize: 12, maxSize: 40)),
      ),
    );
    double size(String t) => tester.widget<Text>(find.byKey(ValueKey('cloud-$t'))).style!.fontSize!;
    expect(size('有趣'), 40);
    expect(size('困難'), 12);
  });

  testWidgets('projector: open answers switch between cards and a live word cloud', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        activity: activityJson(status: 'open', type: 'text'),
        stats: statsJson(type: 'text'),
      ),
      'GET /activities/q1/responses': (o) async => json({
        'source': 'live',
        'phase': 'open',
        'anonymous': false,
        'results': [
          responseJson('r1', text: '很有收穫', name: null),
          responseJson('r2', text: '很有收穫', name: null),
          responseJson('r3', text: '有點難', name: null),
        ],
        'next_cursor': null,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(1280, 900), settle: false);
    await connectLive(tester, api, activities: [liveActivity(type: 'text')]);
    // The console already shows the cloud under the answer count.
    expect(find.byKey(const ValueKey('word-cloud')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wall-r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-很有收穫')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('wall-mode-cloud')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wall-r1')), findsNothing);
    final big = tester.widget<Text>(find.byKey(const ValueKey('cloud-很有收穫'))).style!.fontSize!;
    final small = tester.widget<Text>(find.byKey(const ValueKey('cloud-有點難'))).style!.fontSize!;
    expect(big, greaterThan(small));
    await tester.pumpWidget(const SizedBox());
  });
}
