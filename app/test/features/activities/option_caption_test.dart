import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/activities/activity_labels.dart';

void main() {
  test('an option text that only repeats its letter is not shown twice', () {
    expect(optionText('A', 0), isNull);
    expect(optionText(' B ', 1), isNull);
    expect(optionText('', 2), isNull);
    expect(optionText('A', 1), 'A', reason: 'not its own letter: real text');
    expect(optionText('2', 0), '2');
    expect(optionCaption('A', 0), 'A');
    expect(optionCaption('堆疊', 1), 'B. 堆疊');
  });
}
