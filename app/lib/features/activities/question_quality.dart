/// Question-bank quality gatekeeper (SDD §22.41.2): two rules on the options of a choice question, run while writing one and on an import
/// preview. Plain string rules that would rather miss a flaw than cry wolf. Advice only: nothing is ever blocked.
library;

/// One option as the rules see it. A picture changes what the text alone says, so it is part of the input.
typedef QualityOption = ({String label, bool correct, bool hasImage});

/// Rule 1: the correct option is at least this many times as wide as the longest wrong one…
const longestKeyRatio = 1.5;

/// …and wider by at least this much (6 Chinese characters, or 12 letters).
const longestKeyMinGap = 12;

/// Rule 1 needs this many options (with two, one of them is always "the longest").
const longestKeyMinOptions = 3;

/// Rule 2: from this width on (10 Chinese characters), Chinese options that differ only in a possessive particle or commas
/// count as the same.
const similarLongWidth = 20;

sealed class QualityWarning {
  const QualityWarning();
}

/// The correct option stands out by its length. [option] is its index.
class LongestKey extends QualityWarning {
  const LongestKey(this.option);
  final int option;
}

/// Two options (indices) read practically the same.
class SimilarOptions extends QualityWarning {
  const SimilarOptions(this.first, this.second);
  final int first;
  final int second;
}

/// Chinese characters, kana, hangul and full-width forms take twice the room of a Latin letter.
final _wide = RegExp(r'[ᄀ-ᇿ⺀-鿿가-힯豈-﫿＀-｠\u{20000}-\u{3ffff}]', unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);
final _spaces = RegExp(r'\s+');
const _cjk = r'[⺀-鿿豈-﫿]';
final _spaceByCjk = RegExp('(?<=$_cjk) | (?=$_cjk)');
final _trailing = RegExp(r'(?:[。，、；;,]|(?<=\p{L})\.)+$', unicode: true);

/// How long a text looks: wide characters count 2, others 1.
int textWidth(String s) {
  var n = 0;
  for (final r in s.trim().replaceAll(_spaces, ' ').runes) {
    n += _wide.hasMatch(String.fromCharCode(r)) ? 2 : 1;
  }
  return n;
}

/// What is left of an option once differences no reader would call a different answer are gone: full / half width,
/// extra spaces, a closing full stop or comma, the capital that starts a sentence. Anything that can carry meaning stays:
/// digits, signs, units, capitals elsewhere (Co / CO), negations.
String canonicalOption(String s) {
  final halved = String.fromCharCodes([
    for (final r in s.runes)
      if (r >= 0xff01 && r <= 0xff5e) r - 0xfee0 else if (r == 0x3000) 0x20 else r,
  ]);
  var t = halved.trim().replaceAll(_spaces, ' ').replaceAll(_spaceByCjk, '').replaceAll(_trailing, '').trim();
  // A sentence (three words or more), not a symbol such as "a" / "A".
  if (t.split(' ').length >= 3) t = t[0].toLowerCase() + t.substring(1);
  if (textWidth(t) >= similarLongWidth && RegExp(_cjk).hasMatch(t)) t = t.replaceAll(RegExp('[的,、]'), '');
  return t;
}

/// The warnings of one choice question's options, rule 1 first. Blank options (still being typed) are ignored by
/// rule 2 and keep rule 1 quiet.
List<QualityWarning> checkOptions(List<QualityOption> options) {
  final out = <QualityWarning>[];
  final labels = [for (final o in options) o.label.trim()];

  final keys = [
    for (var i = 0; i < options.length; i++)
      if (options[i].correct) i,
  ];
  if (keys.length == 1 && options.length >= longestKeyMinOptions && labels.every((l) => l.isNotEmpty) && !options.any((o) => o.hasImage)) {
    final key = keys.single;
    final mine = textWidth(labels[key]);
    var other = 0;
    for (var i = 0; i < labels.length; i++) {
      if (i != key && textWidth(labels[i]) > other) other = textWidth(labels[i]);
    }
    // A long number or formula is not a giveaway the way a carefully qualified sentence is.
    if (_letter.hasMatch(labels[key]) && mine >= other * longestKeyRatio && mine - other >= longestKeyMinGap) out.add(LongestKey(key));
  }

  final seen = <String, int>{};
  for (var i = 0; i < options.length; i++) {
    if (labels[i].isEmpty || options[i].hasImage) continue;
    final c = canonicalOption(labels[i]);
    if (c.isEmpty) continue;
    final first = seen[c];
    if (first == null) {
      seen[c] = i;
    } else {
      out.add(SimilarOptions(first, i));
    }
  }
  return out;
}
