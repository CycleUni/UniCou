import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/clustering/answer_clusters.dart';

List<ClusterDoc> docs(List<String> texts) => [for (var i = 0; i < texts.length; i++) ClusterDoc('r$i', texts[i])];

/// The groups as sorted lists of texts.
List<List<String>> texts(ClusterBoard b) => [
  for (final g in b.groups) [for (final id in g.ids) b.doc(id).text]..sort(),
];

Set<String> groupOf(ClusterBoard b, String text) => {
  for (final g in b.groups)
    if (g.ids.any((id) => b.doc(id).text == text))
      for (final id in g.ids) b.doc(id).text,
};

const photo = ['植物行光合作用製造養分', '植物透過光合作用製造養分', '光合作用可以讓植物製造養分'];
const gravity = ['地球引力把蘋果往下拉', '因為地球引力把蘋果拉下來', '蘋果受到地球引力往下掉'];

void main() {
  test('Traditional Chinese answers with shared wording form groups; an unrelated one stays unclustered', () {
    final b = ClusterBoard.build(docs([...photo, ...gravity, '我不知道耶']));
    expect(b.groups, hasLength(2));
    expect(groupOf(b, photo.first), photo.toSet());
    expect(groupOf(b, gravity.first), gravity.toSet());
    expect([for (final id in b.loose) b.doc(id).text], ['我不知道耶']);
    expect(b.looseRatio, closeTo(1 / 7, 1e-9));
    final g = b.groups.firstWhere((g) => g.ids.any((id) => b.doc(id).text == photo.first));
    expect(photo, contains(b.representative(g).text));
    expect(b.terms(g).map((t) => t.term), contains('光合'));
  });

  test('negation, numbers and direction words keep opposite answers apart', () {
    final b = ClusterBoard.build(
      docs([
        '溫度上升時氣體體積會增加', '溫度上升氣體的體積增加', //
        '溫度上升時氣體體積不會增加', '溫度上升氣體體積不會增加', //
        '溫度上升時氣體體積會減少', '溫度上升氣體的體積減少', //
        '答案是 12 公尺', '答案是12公尺', '答案是 21 公尺', '答案是２１公尺',
      ]),
    );
    expect(groupOf(b, '溫度上升時氣體體積會增加'), {'溫度上升時氣體體積會增加', '溫度上升氣體的體積增加'});
    expect(groupOf(b, '溫度上升時氣體體積不會增加'), {'溫度上升時氣體體積不會增加', '溫度上升氣體體積不會增加'});
    expect(groupOf(b, '溫度上升時氣體體積會減少'), {'溫度上升時氣體體積會減少', '溫度上升氣體的體積減少'});
    expect(groupOf(b, '答案是 12 公尺'), {'答案是 12 公尺', '答案是12公尺'});
    expect(groupOf(b, '答案是 21 公尺'), {'答案是 21 公尺', '答案是２１公尺'});
    // "very" is not a negation.
    expect(answerSignature('非常重要'), answerSignature('重要'));
    expect(answerSignature("it doesn't grow"), isNot(answerSignature('it does grow')));
    expect(answerSignature('3.14'), isNot(answerSignature('3.15')));
  });

  test('full-width, case and punctuation do not matter; the same answers give the same board in any order', () {
    final b = ClusterBoard.build(docs(['ＴＣＰ！', 'tcp', 'Tcp。']));
    expect(b.groups.single.size, 3);
    final all = [...photo, ...gravity, '不知道', 'TCP', 'tcp'];
    final one = ClusterBoard.build(docs(all));
    final two = ClusterBoard.build(docs(all.reversed.toList()));
    expect(texts(two), unorderedEquals(texts(one)));
  });

  test('a teacher keyword collects its answers first, and a mixed group is flagged', () {
    final b = ClusterBoard.build(docs([...photo, '植物不行光合作用', ...gravity]), keywords: ['光合作用']);
    final g = b.groups.first;
    expect(g.keyword, '光合作用');
    expect(g.size, 4);
    expect(b.isMixed(g), isTrue);
    expect(b.isMixed(b.groups[1]), isFalse);
  });

  test('merge, split, move and one-tap assignment change the board and are kept when answers arrive', () {
    final all = docs([...photo, ...gravity, '引力']);
    final b = ClusterBoard.build(all);
    final first = b.groups[0].key;
    final second = b.groups[1].key;
    b.togglePin(first);
    b.merge(second, first);
    expect(b.groups, hasLength(1));
    expect(b.groups.single.pinned, isTrue);
    expect(b.edited, isTrue);

    final moved = b.groups.single.ids.first;
    b.split(moved);
    expect(b.groups.first.ids, [moved]);
    b.move(moved, null);
    expect(b.loose, contains(moved));
    expect(b.groups, hasLength(1));

    expect(b.assignLoose(), greaterThan(0));
    expect(b.loose, isEmpty);

    // A new answer joins the merged group; one that is gone leaves; the merge stays.
    b.sync([...all.skip(1), const ClusterDoc('new', '植物靠光合作用製造養分')]);
    expect(b.groups, hasLength(1));
    expect(b.groups.single.ids, contains('new'));
    expect(b.groups.single.ids, isNot(contains('r0')));
    expect(b.total, 7);

    b.regroup();
    expect(b.edited, isFalse);
    expect(b.groups.length, greaterThan(1));
  });

  test('an untouched board is grouped again on sync and keeps its pin', () {
    final b = ClusterBoard.build(docs([...photo, ...gravity]));
    final g = b.groups.firstWhere((g) => g.ids.contains('r0'));
    b.togglePin(g.key);
    b.sync(docs([...photo, ...gravity, '植物行光合作用製造養分']));
    expect(b.groups.where((g) => g.pinned).single.ids, contains('r0'));
  });

  test('300 answers group well within the 10 second target; more than the cap are counted, not compared', () {
    const topics = ['光合作用製造養分', '地球引力往下拉', '供給增加價格下跌', '網路協定傳輸資料', '細胞分裂產生子代', '摩擦力讓物體停下'];
    const frames = ['因為', '我認為是因為', '應該是', '老師說過', ''];
    final many = [for (var i = 0; i < 300; i++) '${frames[i % frames.length]}${topics[i % topics.length]}${'喔' * (i % 3)}'];
    final watch = Stopwatch()..start();
    final b = ClusterBoard.build(docs(many));
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    expect(b.groups.length, inInclusiveRange(6, 12));
    expect(b.total, 300);

    // The worst case the board accepts: 1,000 different long answers.
    final long = [
      for (var i = 0; i < 1100; i++) '第$i號${String.fromCharCodes([for (var j = 0; j < 180; j++) 0x4E00 + (i * 7 + j * 13) % 3000])}',
    ];
    watch.reset();
    final big = ClusterBoard.build(docs(long));
    expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
    expect(big.total, ClusterRules.maxDocs);
    expect(big.skipped, 100);
  });
}
