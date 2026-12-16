import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/layout/breakpoints.dart';

void main() {
  test('Material 3 window size classes (SDD §16.5)', () {
    expect(WindowSize.ofWidth(0), WindowSize.compact);
    expect(WindowSize.ofWidth(599.9), WindowSize.compact);
    expect(WindowSize.ofWidth(600), WindowSize.medium);
    expect(WindowSize.ofWidth(839), WindowSize.medium);
    expect(WindowSize.ofWidth(840), WindowSize.expanded);
    expect(WindowSize.ofWidth(1199), WindowSize.expanded);
    expect(WindowSize.ofWidth(1200), WindowSize.large);
    expect(WindowSize.medium.showsTwoPanes, isFalse);
    expect(WindowSize.expanded.showsTwoPanes, isTrue);
    expect(WindowSize.compact.showsListDetail, isFalse);
    expect(WindowSize.medium.showsListDetail, isTrue);
  });
}
