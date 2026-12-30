import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/network/take_a_test.dart';

void main() {
  test('secure as a bool or a text, in any case', () {
    for (final (Object? answer, bool? secure) in [
      ('{"secure":true}', true),
      ('{"secure":false}', false),
      ('{"secure":"true","messageKey":"x"}', true),
      ('{"secure":"True"}', true),
      ('{"secure":" TRUE "}', true),
      ('{"secure":"false"}', false),
      ('{"secure":"yes"}', false),
      ('{"secure":1}', false),
      ('{}', false),
      ({'secure': 'true'}, true),
      ({'secure': true}, true),
      ('not json', null),
      ('[]', null),
      ('"true"', null),
      ('', null),
      (null, null),
    ]) {
      expect(parseTakeATestSecure(answer), secure, reason: '$answer');
    }
  });

  test('outside a web page there is no Take a Test', () async {
    expect(inTakeATest(), isFalse);
    expect(await takeATestSecure(), isNull);
    expect(await requestTakeATestLockdown(), isFalse);
  });
}
