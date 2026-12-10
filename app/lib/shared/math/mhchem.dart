/// A subset of mhchem's `\ce{…}` turned into plain TeX (SDD §22.53.1): the typesetter has no mhchem.
///
/// Covered: formulas with subscripts (`H2O`, `Ca(OH)2`), charges (`Na+`, `SO4^2-`, `Fe^{3+}`), isotopes
/// (`^{14}C`), coefficients, state symbols, bonds (`-`, `=`, `#`), hydrates (`CuSO4*5H2O`), reaction arrows
/// (`->`, `<-`, `<->`, `<=>`, with `[above][below]` labels), precipitate `v` and gas `^`.
library;

import 'math_syntax.dart';

/// Replaces every `\ce{…}` of a formula.
String expandChemistry(String tex) {
  final out = StringBuffer();
  var from = 0;
  while (true) {
    final at = tex.indexOf(r'\ce{', from);
    final end = at < 0 ? -1 : braceEnd(tex, at + 3);
    if (end < 0) break;
    out
      ..write(tex.substring(from, at))
      ..write('{${ceToTex(tex.substring(at + 4, end - 1))}}');
    from = end;
  }
  out.write(tex.substring(from));
  return out.toString();
}

const _arrows = {'<=>': r'\rightleftharpoons', '<->': r'\longleftrightarrow', '->': r'\longrightarrow', '<-': r'\longleftarrow'};
final _arrow = RegExp(r'^(<=>|<->|->|<-)(?:\[([^\]]*)\])?(?:\[([^\]]*)\])?$');
final _coefficient = RegExp(r'^(?:\d+/\d+|\d+(?:\.\d+)?)');
final _state = RegExp(r'^\((aq|s|l|g)\)');
final _charge = RegExp(r'^(?:\d*[+\-]|\d+|[A-Za-z])');
final _letters = RegExp(r'^[A-Za-z]+');
final _digits = RegExp(r'^\d+');
final _command = RegExp(r'^\\(?:[A-Za-z]+|.)');

/// The inside of one `\ce{…}`.
String ceToTex(String ce) {
  final out = <String>[];
  var coefficient = false;
  for (final word in _words(ce)) {
    final arrow = _arrow.firstMatch(word);
    final String tex;
    if (arrow != null) {
      tex = _arrowTex(arrow.group(1)!, arrow.group(2), arrow.group(3));
    } else if (word == '+') {
      tex = '+';
    } else if (word == '=') {
      tex = '=';
    } else if (word == 'v') {
      tex = r'\downarrow';
    } else if (word == '^') {
      tex = r'\uparrow';
    } else {
      tex = _species(word);
    }
    // "2 H2O": a thin space between the number and what it counts.
    if (coefficient && arrow == null) out.add(r'\,');
    coefficient = _coefficient.stringMatch(word) == word;
    out.add(tex);
  }
  return out.join(' ');
}

/// Split at spaces outside braces and brackets (an arrow label may hold spaces).
List<String> _words(String s) {
  final words = <String>[];
  final word = StringBuffer();
  var depth = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (c == '{' || c == '[') depth++;
    if ((c == '}' || c == ']') && depth > 0) depth--;
    if (depth == 0 && c.trim().isEmpty) {
      if (word.isNotEmpty) words.add(word.toString());
      word.clear();
    } else {
      word.write(c);
    }
  }
  if (word.isNotEmpty) words.add(word.toString());
  return words;
}

String _arrowTex(String kind, String? above, String? below) {
  if ((above ?? '').isEmpty && (below ?? '').isEmpty) return _arrows[kind]!;
  String label(String? s) => (s ?? '').isEmpty ? '' : '\\text{$s}';
  if (kind == '->' || kind == '<-') {
    final name = kind == '->' ? r'\xrightarrow' : r'\xleftarrow';
    return '$name${(below ?? '').isEmpty ? '' : '[${label(below)}]'}{${label(above)}}';
  }
  var tex = '\\mathrel{${_arrows[kind]}}';
  if ((above ?? '').isNotEmpty) tex = '\\overset{${label(above)}}{$tex}';
  if ((below ?? '').isNotEmpty) tex = '\\underset{${label(below)}}{$tex}';
  return tex;
}

/// One formula such as `2H2O(l)` or `SO4^2-`.
String _species(String w) {
  final out = StringBuffer();
  var i = 0;
  final lead = _coefficient.stringMatch(w);
  if (lead != null) {
    out.write(lead);
    if (lead.length < w.length) out.write(r'\,');
    i = lead.length;
  }
  // Whether a digit or sign here belongs to what was just written.
  var atom = false;
  var scripted = false;
  while (i < w.length) {
    final rest = w.substring(i);
    final c = w[i];
    final state = _state.firstMatch(rest);
    if (state != null) {
      out.write('\\,\\mathrm{(${state.group(1)})}');
      i += state.group(0)!.length;
      atom = false;
      continue;
    }
    if (_letters.stringMatch(rest) case final run?) {
      out.write('\\mathrm{$run}');
      i += run.length;
      atom = true;
      scripted = false;
    } else if (_digits.stringMatch(rest) case final run?) {
      out.write(atom ? '_{$run}' : run);
      i += run.length;
    } else if (c == '^' || c == '_') {
      final (body, next) = _script(w, i + 1);
      if (body == null) {
        out.write(c == '^' ? r'\uparrow' : r'\_');
        i++;
      } else {
        // Before any atom (an isotope) the scripts hang on an empty group.
        if (!atom && !scripted) out.write('{}');
        out.write('$c{$body}');
        scripted = true;
        i = next;
      }
    } else if ((c == '+' || c == '-') && atom && _endsAtom(w, i + 1)) {
      out.write('^{$c}');
      i++;
    } else if (c == '-') {
      out.write(r'{-}');
      atom = false;
      i++;
    } else if (c == '=') {
      out.write(r'{=}');
      atom = false;
      i++;
    } else if (c == '#') {
      out.write(r'{\equiv}');
      atom = false;
      i++;
    } else if (c == '*' || c == '.') {
      out.write(r'{\cdot}');
      atom = false;
      i++;
    } else if (c == ')' || c == ']') {
      out.write(c);
      atom = true;
      scripted = false;
      i++;
    } else if (c == r'\') {
      final name = _command.stringMatch(rest) ?? r'\';
      out.write(name);
      i += name.length;
      while (i < w.length && w[i] == '{') {
        final end = braceEnd(w, i);
        if (end < 0) break;
        out.write(w.substring(i, end));
        i = end;
      }
      atom = true;
    } else {
      out.write(c);
      atom = false;
      i++;
    }
  }
  return out.toString();
}

/// A charge sign ends the formula, a bracket or comes before a state symbol; `C-C` is a bond.
bool _endsAtom(String w, int i) => i >= w.length || w[i] == ')' || w[i] == ']' || _state.hasMatch(w.substring(i));

/// The script after `^` / `_` at [i]: `{…}`, or `2-` / `+` / `14` / one letter.
(String?, int) _script(String w, int i) {
  if (i >= w.length) return (null, i);
  if (w[i] == '{') {
    final end = braceEnd(w, i);
    return end < 0 ? (null, i) : (w.substring(i + 1, end - 1), end);
  }
  final m = _charge.stringMatch(w.substring(i));
  return m == null ? (null, i) : (m, i + m.length);
}
