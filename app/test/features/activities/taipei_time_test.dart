import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/activities/activity_labels.dart';

void main() {
  test('Taipei wall time round-trips independent of the device zone (UTC+8)', () {
    final epoch = DateTime.utc(2030, 1, 2, 1, 30).millisecondsSinceEpoch; // 09:30 Taipei
    expect(taipeiWall(epoch), DateTime(2030, 1, 2, 9, 30));
    expect(taipeiEpoch(DateTime(2030, 1, 2, 9, 30)), epoch);
    expect(taipeiText(epoch), '2030-01-02 09:30');
    // crossing midnight
    expect(taipeiText(DateTime.utc(2030, 1, 1, 16, 5).millisecondsSinceEpoch), '2030-01-02 00:05');
  });
}
