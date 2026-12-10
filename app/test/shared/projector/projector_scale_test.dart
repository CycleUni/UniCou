import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/theme/projector_scale.dart';

void main() {
  group('projectorFontSize: short side / 18, between 28 and 64 sp', () {
    test('follows the short side, not the width', () {
      expect(projectorFontSize(const Size(1280, 720)), 40);
      expect(projectorFontSize(const Size(720, 1280)), 40, reason: 'portrait uses the same short side');
      expect(projectorFontSize(const Size(1920, 1080)), 60);
      expect(projectorFontSize(const Size(1024, 768)), closeTo(42.67, 0.01));
    });

    test('never under 28 and never over 64', () {
      expect(projectorFontSize(const Size(390, 844)), 28);
      expect(projectorFontSize(const Size(100, 100)), 28);
      expect(projectorFontSize(const Size(3840, 2160)), 64);
    });

    test('the text scale lands the 25 sp heading on that size (1.6 at 720p, as before)', () {
      expect(projectorTextScaleFor(const Size(1280, 720)), closeTo(1.6, 1e-9));
      expect(projectorTextScaleFor(const Size(1920, 1080)) * projectorBaseFontSize, closeTo(60, 1e-9));
    });
  });

  test('shapes: 16:9 and 16:10 are wide, 4:3 standard, upright portrait', () {
    expect(projectorShapeOf(const Size(1920, 1080)), ProjectorShape.wide);
    expect(projectorShapeOf(const Size(1280, 800)), ProjectorShape.wide);
    expect(projectorShapeOf(const Size(1024, 768)), ProjectorShape.standard);
    expect(projectorShapeOf(const Size(768, 1024)), ProjectorShape.portrait);
    expect(projectorShapeOf(const Size(0, 0)), ProjectorShape.wide);
  });

  test('safe insets stay within sane bounds on every screen', () {
    for (final s in const [Size(1920, 1080), Size(1024, 768), Size(768, 1024), Size(360, 640), Size(3840, 2160)]) {
      final i = projectorSafeInsets(s);
      expect(i.left, inInclusiveRange(16, 64), reason: '$s');
      expect(i.top, inInclusiveRange(8, 24), reason: '$s');
      expect(i.bottom, inInclusiveRange(12, 40), reason: '$s');
    }
  });

  group('projectorColumns', () {
    int cols(int n, double h, {double row = 80}) => projectorColumns(count: n, availableHeight: h, rowHeight: row);

    test('one column while the rows fit without shrinking much', () {
      expect(cols(4, 400), 1);
      expect(cols(6, 400), 1, reason: '6 × 80 = 480; 400 / 480 = 0.83');
      expect(cols(7, 400), 1, reason: '400 / 560 = 0.71 is still above the 0.7 floor');
    });

    test('more rows go to two and three columns instead of shrinking away', () {
      expect(cols(8, 400), 2);
      expect(cols(12, 400), 2);
      expect(cols(15, 400), 3);
      expect(cols(30, 400), 3, reason: 'capped; the page scrolls at full size beyond that');
    });

    test('degenerate input is one column', () {
      expect(cols(1, 10), 1);
      expect(cols(0, 400), 1);
      expect(projectorColumns(count: 5, availableHeight: 0, rowHeight: 80), 1);
    });
  });
}
