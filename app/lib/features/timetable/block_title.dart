import 'package:material_ui/material_ui.dart';

/// The text and the size of a title made to fit a cell, see [fitBlockTitle].
typedef BlockTitle = ({String text, double fontSize});

extension BlockTitleLines on BlockTitle {
  /// Whether all of it shows in [lines] lines.
  bool fits(TextStyle style, TextScaler scaler, {required double width, required int lines}) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(fontSize: fontSize),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: lines,
    )..layout(maxWidth: width);
    final whole = !painter.didExceedMaxLines;
    painter.dispose();
    return whole;
  }
}

/// A course title in a timetable cell, which is narrower than many English words. The engine would cut such a word anywhere
/// ("Marketin / g"): the title gets a little smaller so that its longest word fits, and a word that is still too long is
/// broken between syllables with a hyphen ("manage- / ment"). Text without such words (Chinese) stays as it is.
BlockTitle fitBlockTitle(String title, {required TextStyle style, required TextScaler scaler, required double width}) {
  final full = style.fontSize ?? 12;
  final words = _word.allMatches(title).map((m) => m[0]!).toSet();
  if (words.isEmpty || width <= 0) return (text: title, fontSize: full);
  final painter = TextPainter(textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1);
  double widthOf(String s, double size) =>
      (painter
            ..text = TextSpan(
              text: s,
              style: style.copyWith(fontSize: size),
            )
            ..layout())
          .width;
  try {
    var size = full;
    double longest() => words.map((w) => widthOf(w, size)).reduce((a, b) => a > b ? a : b);
    final least = full < minBlockTitleSize ? full : minBlockTitleSize;
    while (longest() > width && size > least) {
      size = size - 0.5 < least ? least : size - 0.5;
    }
    final text = title.replaceAllMapped(_word, (m) {
      final parts = <String>[];
      var rest = m[0]!;
      while (widthOf(rest, size) > width) {
        final at = syllableBreaks(rest).where((k) => widthOf('${rest.substring(0, k)}-', size) <= width).lastOrNull;
        if (at == null) break;
        parts.add('${rest.substring(0, at)}-');
        rest = rest.substring(at);
      }
      // A line may end at the zero-width space; the hyphen before it is only there where the whole word does not fit.
      return [...parts, rest].join('\u200b');
    });
    return (text: text, fontSize: size);
  } finally {
    painter.dispose();
  }
}

/// Smaller than this a title is hard to read; long words are broken instead.
const minBlockTitleSize = 10.5;

/// Latin words long enough to be broken.
final _word = RegExp(r'[A-Za-z\u00c0-\u024f]{6,}');

const _vowels = 'aeiouyàáâäãåèéêëìíîïòóôöõùúûü';
const _together = {'th', 'ch', 'sh', 'ph', 'wh', 'ck', 'qu', 'gh'};

/// Where [word] may be broken, roughly by English syllables: before a single consonant between vowels, inside a group of
/// consonants after its first, and before "ing". Never fewer than two letters before a break or three after it.
List<int> syllableBreaks(String word) {
  final w = word.toLowerCase();
  bool vowel(int i) => _vowels.contains(w[i]);
  final ing = w.endsWith('ing') && w.length > 5 && !vowel(w.length - 4) ? w.length - 3 : null;
  final breaks = <int>[];
  for (var i = 1; i < w.length - 1; i++) {
    if (!vowel(i - 1) || vowel(i)) continue;
    // The consonants from i up to the next vowel.
    var end = i;
    while (end < w.length && !vowel(end)) {
      end++;
    }
    if (end == w.length) break;
    final pair = end - i >= 2 ? w.substring(i, i + 2) : '';
    final at = end - i == 1 || _together.contains(pair) ? i : i + 1;
    if (at >= 2 && w.length - at >= 3 && (ing == null || at < ing - 1)) breaks.add(at);
  }
  return [...breaks, ?ing];
}
