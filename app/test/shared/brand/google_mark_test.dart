import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/shared/brand/google_mark.dart';

void main() {
  test('the G has its four colors, each at its place, and an open middle', () async {
    final recorder = ui.PictureRecorder();
    const GoogleMarkPainter().paint(ui.Canvas(recorder), const ui.Size.square(48));
    final image = await recorder.endRecording().toImage(48, 48);
    final bytes = (await image.toByteData())!;
    int at(int x, int y) => bytes.getUint32((y * 48 + x) * 4);
    int rgba(ui.Color c) => ((c.toARGB32() & 0xFFFFFF) << 8) | 0xFF;
    expect(at(24, 4), rgba(GoogleMarkPainter.red));
    expect(at(40, 24), rgba(GoogleMarkPainter.blue));
    expect(at(4, 24), rgba(GoogleMarkPainter.yellow));
    expect(at(24, 43), rgba(GoogleMarkPainter.green));
    expect(at(18, 24), 0);
    expect(at(44, 14), 0, reason: 'the opening of the G');
  });
}
