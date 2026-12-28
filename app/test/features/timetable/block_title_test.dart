import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/timetable/block_title.dart';

/// In tests every letter is as wide as the font is high.
({String text, double fontSize}) _fit(String title, double width) =>
    fitBlockTitle(title, style: const TextStyle(fontSize: 12), scaler: TextScaler.noScaling, width: width);

void main() {
  test('words break between syllables', () {
    String parts(String w) {
      final at = [0, ...syllableBreaks(w), w.length];
      return [for (var i = 1; i < at.length; i++) w.substring(at[i - 1], at[i])].join('-');
    }

    expect(parts('management'), 'ma-na-ge-ment');
    expect(parts('Marketing'), 'Mar-ket-ing');
    expect(parts('behaviour'), 'be-ha-viour');
    expect(parts('Introduction'), 'In-tro-duc-tion');
    expect(parts('mathematics'), 'ma-the-ma-tics');
  });

  testWidgets('a title that fits stays as it is, and so does Chinese', (tester) async {
    expect(_fit('Marketing', 120), (text: 'Marketing', fontSize: 12.0));
    expect(_fit('行銷管理與消費者行為', 30), (text: '行銷管理與消費者行為', fontSize: 12.0));
  });

  testWidgets('a little smaller first, then a hyphen; no letter is lost', (tester) async {
    expect(_fit('Marketing', 95), (text: 'Marketing', fontSize: 10.5));
    final r = _fit('Marketing management', 80);
    expect(r, (text: 'Market-\u200bing manage-\u200bment', fontSize: 10.5));
    const style = TextStyle(fontSize: 12);
    expect(r.fits(style, TextScaler.noScaling, width: 80, lines: 4), isTrue);
    expect(r.fits(style, TextScaler.noScaling, width: 80, lines: 3), isFalse);
    // Too narrow for any syllable: left to the engine.
    expect(_fit('Marketing', 10).text, 'Marketing');
  });
}
