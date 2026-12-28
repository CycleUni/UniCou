// tool/check_l10n.dart: what counts as an untranslated string.
import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_l10n.dart';

void main() {
  const path = 'app_en.arb';
  List<String> run(Map<String, dynamic> zh, Map<String, dynamic> en) => check(zh, en, path);

  test('a translated message passes; @ metadata is ignored', () {
    expect(run({'a': '你好', '@a': <String, dynamic>{}}, {'a': 'Hello', '@a': <String, dynamic>{}}), isEmpty);
  });

  test('a missing key, an unknown key and an empty value fail', () {
    expect(run({'a': '你好'}, {}), ['$path: missing translation: a']);
    expect(run({'a': '你好'}, {'a': '你好', 'b': 'x'}).where((p) => p.contains('unknown key')), hasLength(1));
    expect(run({'a': '你好'}, {'a': ' '}).first, contains('empty translation'));
  });

  test('a copy of the Chinese text fails unless the key is allowed to be the same', () {
    expect(run({'a': '你好'}, {'a': '你好'}).any((p) => p.contains('identical')), isTrue);
    expect(run({'exportFormatCsv': 'CSV'}, {'exportFormatCsv': 'CSV'}), isEmpty);
  });

  test('Chinese left inside an English message fails unless the key quotes it on purpose', () {
    expect(run({'a': '你好'}, {'a': 'Hello 你好'}).single, contains('still contains Chinese'));
    expect(run({'languageZhTw': '欄位 {n}'}, {'languageZhTw': 'name (or 姓名) {n}'}), isEmpty);
  });

  test('placeholders must match at the top level, plural branches do not count', () {
    expect(topLevelArgs('{count, plural, =0{none} other{{count} left}} of {max}'), {'count', 'max'});
    expect(run({'a': '{n} 個'}, {'a': '{count} items'}).single, contains('placeholders differ'));
    expect(run({'a': '{n, plural, other{{n} 個}}'}, {'a': '{n, plural, one{# item} other{{n} items}}'}), isEmpty);
  });
}
