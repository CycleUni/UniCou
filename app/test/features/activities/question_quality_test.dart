import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/question_quality.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'editor_test.dart' show fillChoice, staffApi, tapKey;

/// [key] = index of the correct option.
List<QualityWarning> check(List<String> labels, {int key = 0, bool image = false}) =>
    checkOptions([for (var i = 0; i < labels.length; i++) (label: labels[i], correct: i == key, hasImage: image)]);

bool longest(List<String> labels, {int key = 0}) => check(labels, key: key).any((w) => w is LongestKey);
bool similar(List<String> labels) => check(labels, key: -1).any((w) => w is SimilarOptions);

void main() {
  group('the correct option is much longest', () {
    test('Chinese and English', () {
      expect(longest(['細胞膜由磷脂雙層構成並嵌有蛋白質', '細胞壁', '細胞核', '葉綠體']), isTrue);
      expect(longest(['It lowers the activation energy of the reaction', 'It adds heat', 'It adds mass', 'Nothing']), isTrue);
      expect(longest(['細胞壁', '細胞核', '細胞膜由磷脂雙層構成並嵌有蛋白質'], key: 2), isTrue);
    });

    test('stays quiet when the difference is ordinary', () {
      expect(longest(['玉山', '雪山', '合歡山']), isFalse);
      // Longer, but short words: under the absolute gap.
      expect(longest(['Kaohsiung', 'Rome', 'Oslo']), isFalse);
      // Long, but not 1.5 times the longest wrong one.
      expect(longest(['粒線體是細胞產生能量的主要場所', '葉綠體是植物進行光合作用的地方', '核糖體']), isFalse);
      // A wrong option is the long one.
      expect(longest(['短', '這是一個寫得非常非常長的錯誤選項', '短']), isFalse);
    });

    test('needs three filled text options and exactly one key', () {
      expect(longest(['這是一個寫得非常非常長的正確選項', '錯']), isFalse);
      expect(longest(['這是一個寫得非常非常長的正確選項', '錯', '']), isFalse);
      expect(check(['這是一個寫得非常非常長的正確選項', '錯', '誤'], image: true), isEmpty);
      expect(
        checkOptions([
          (label: '這是一個寫得非常非常長的正確選項', correct: true, hasImage: false),
          (label: '另一個', correct: true, hasImage: false),
          (label: '錯', correct: false, hasImage: false),
        ]),
        isEmpty,
      );
      expect(longest(['這是一個寫得非常非常長的選項', '錯', '誤'], key: -1), isFalse);
      // Digits and signs only.
      expect(longest(['3.14159265358979', '3', '4']), isFalse);
    });
  });

  group('practically the same options', () {
    test('differences nobody would call another answer', () {
      expect(similar(['光合作用', '光合作用']), isTrue);
      expect(similar(['光合作用。', ' 光合作用']), isTrue);
      expect(similar(['ＡＴＰ', 'ATP']), isTrue);
      expect(similar(['光合 作用', '光合作用']), isTrue);
      expect(similar(['The cell membrane.', 'the cell  membrane']), isTrue);
      expect(similar(['粒線體是細胞產生能量的主要場所', '粒線體是細胞產生能量主要場所']), isTrue);
      final w = check(['甲', '乙', '甲'], key: -1).single as SimilarOptions;
      expect((w.first, w.second), (0, 2));
    });

    test('pairs that mean different things are left alone', () {
      for (final pair in [
        ['是', '不是'],
        ['會增加', '會減少'],
        ['increase', 'decrease'],
        ['The price will increase', 'The price will not increase'],
        ['溫度升高時反應速率會跟著變快', '溫度升高時反應速率不會跟著變快'],
        ['當 x 大於零時函數值會持續遞增', '當 x 小於零時函數值會持續遞增'],
        ['5 cm', '5 mm'],
        ['x = 2', 'x = 3'],
        ['12.5', '12.6'],
        ['1000', '10000'],
        ['x+1', 'x-1'],
        ['5!', '5'],
        ['.5', '5'],
        ['Co', 'CO'],
        ['a', 'A'],
        ['目的', '目'],
        ['他高興的跑', '他高興跑'],
        ['He is a teacher', 'He is the teacher'],
        ['以上皆是', '以上皆非'],
      ]) {
        expect(similar(pair), isFalse, reason: '$pair');
      }
    });

    test('blank options (still being typed) are not duplicates', () => expect(check(['', '', ''], key: -1), isEmpty));
  });

  testWidgets('editor: warns while typing and still saves', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(activityJson(), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 2000));
    expect(find.textContaining('幾乎一模一樣'), findsNothing);
    await fillChoice(tester, options: ['二', '二。']);
    await tester.pump();
    expect(find.text('選項 A 和 B 幾乎一模一樣。'), findsOneWidget);
    expect(find.text('只是提醒，不影響儲存和使用。'), findsOneWidget);
    await tapKey(tester, 'act-save');
    expect(sent!['status'], 'ready');
  });
}
