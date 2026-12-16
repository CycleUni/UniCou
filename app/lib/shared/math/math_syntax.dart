/// Where the formulas are in a question or option text (SDD §22.53.1). Pure.
///
/// Inline `\( … \)`, display `\[ … \]` or `$$ … $$`, and a bare `\ce{ … }` for a chemical formula. A single `$`
/// is never a delimiter: "NT$100" and prompts written before formulas existed stay plain text.
library;

/// Longest single formula that is typeset; longer ones stay as typed (parsing cost).
const mathMaxFormulaChars = 600;

/// Formulas typeset per text; the rest stay as typed.
const mathMaxFormulas = 40;

class MathPart {
  const MathPart.text(this.source) : tex = null, display = false;
  const MathPart.formula(this.source, String this.tex, {this.display = false});

  /// The text exactly as typed (delimiters included for a formula).
  final String source;

  /// The formula without its delimiters; null for plain text.
  final String? tex;
  final bool display;

  bool get isFormula => tex != null;
}

/// Commands that define macros (expansion bombs) or draw boxes of any size. A formula using one is shown as typed.
final _refused = RegExp(
  r'\\(?:def|gdef|edef|xdef|let|futurelet|newcommand|renewcommand|providecommand|global|long|rule|href|url|includegraphics|html[A-Za-z]*)(?![A-Za-z])',
);

const _pairs = [(r'$$', r'$$', true), (r'\[', r'\]', true), (r'\(', r'\)', false)];

/// Cheap test before parsing: most texts have no formula at all.
bool mayHaveMath(String s) => s.contains(r'$$') || s.contains(r'\(') || s.contains(r'\[') || s.contains(r'\ce{');

/// The index just past the brace group that opens at [open]; -1 when it never closes.
int braceEnd(String s, int open) {
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    final c = s[i];
    if (c == r'\') {
      i++;
    } else if (c == '{') {
      depth++;
    } else if (c == '}') {
      if (--depth == 0) return i + 1;
    }
  }
  return -1;
}

List<MathPart> splitMath(String s) {
  if (!mayHaveMath(s)) return [MathPart.text(s)];
  final parts = <MathPart>[];
  var plainFrom = 0;
  var formulas = 0;
  var i = 0;
  void add(int end, String tex, bool display) {
    if (i > plainFrom) parts.add(MathPart.text(s.substring(plainFrom, i)));
    parts.add(MathPart.formula(s.substring(i, end), tex, display: display));
    formulas++;
    plainFrom = i = end;
  }

  outer:
  while (i < s.length && formulas < mathMaxFormulas) {
    if (s.startsWith(r'\ce{', i)) {
      final end = braceEnd(s, i + 3);
      if (end > 0 && _usable(s.substring(i, end))) {
        add(end, s.substring(i, end), false);
        continue;
      }
    }
    for (final (open, close, display) in _pairs) {
      if (!s.startsWith(open, i)) continue;
      final at = s.indexOf(close, i + open.length);
      if (at < 0) break;
      final tex = s.substring(i + open.length, at);
      if (_usable(tex)) {
        add(at + close.length, tex, display);
      } else {
        // Shown as typed, and nothing inside it is read as another formula.
        i = at + close.length;
      }
      continue outer;
    }
    // A backslash escapes the next character, so `\\(` is a literal.
    i += s[i] == r'\' && i + 1 < s.length && s[i + 1] == r'\' ? 2 : 1;
  }
  if (plainFrom < s.length) parts.add(MathPart.text(s.substring(plainFrom)));
  return parts;
}

bool _usable(String tex) => tex.trim().isNotEmpty && tex.length <= mathMaxFormulaChars && !_refused.hasMatch(tex);
