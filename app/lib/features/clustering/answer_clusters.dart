/// Groups short open answers by the words they share (SDD §22.54), computed on the teacher's device: no model,
/// no service, nothing new on the server or on the answering path.
///
/// Chinese has no spaces, so a run of Han characters is read as single characters and overlapping pairs; Latin
/// words and numbers are taken whole. Each answer becomes a TF-IDF vector and joins the most similar group
/// (cosine). Answers that differ in negation (Chinese negation characters, "not", …), in the numbers they name or in a
/// direction word ("increase" / "decrease" and their Chinese counterparts) are never grouped automatically, since they
/// share almost every character and mean the opposite.
///
/// This only sees shared wording: a paraphrase in other words lands in another group or in the unclustered
/// pool, and an answer that reuses the words to say something wrong lands with the right ones. The teacher reads
/// and rearranges the result; nothing is decided by it.
library;

import 'dart:math' as math;

/// One answer to be grouped. [id] is whatever the caller needs to find it again; it carries no identity.
class ClusterDoc {
  const ClusterDoc(this.id, this.text);
  final String id;
  final String text;
}

/// One group on the board.
class ClusterGroup {
  ClusterGroup(this.key, this.ids, {this.keyword});

  /// Stable while the board lives.
  final int key;
  final List<String> ids;

  /// The teacher's keyword this group was made for.
  final String? keyword;
  bool pinned = false;

  int get size => ids.length;
}

/// Tuning, in one place.
class ClusterRules {
  ClusterRules._();

  /// Answers beyond this are left out (a large class is ~300).
  static const maxDocs = 1000;

  /// Only the start of a long answer is compared.
  static const maxChars = 200;

  /// Cosine similarity to a group's center needed to join it on its own.
  static const join = 0.3;

  /// Lower bar for "assign the unclustered ones", which the teacher asks for.
  static const assign = 0.12;
}

final _han = RegExp(r'\p{Script=Han}+', unicode: true);
final _word = RegExp(r"[a-zÀ-ɏ]+(?:'[a-z]+)?|\d+(?:\.\d+)?", unicode: true);
final _number = RegExp(r'\d+(?:\.\d+)?');
final _separators = RegExp(r'[\p{P}\p{S}\s]+', unicode: true);

/// Particles and filler that would make unrelated answers look alike.
final _hanStop = RegExp('[的了是在和與及也就都而這那嗎呢吧啊喔哦呀個之其很會]');

const _latinStop = {
  'a', 'an', 'the', 'and', 'or', 'but', 'of', 'to', 'in', 'on', 'at', 'for', 'with', 'is', 'are', 'was', 'were', //
  'be', 'it', 'its', 'this', 'that', 'i', 'you', 'he', 'she', 'we', 'they', 'my', 'your', 'so', 'as', 'by',
  'do', 'does', 'did', 'have', 'has', 'had', 'can', 'will', 'just', 'very', 'from', 'if', 'than', 'then', 'there',
};

/// Words that contain a negation character without negating anything.
final _notNegation = RegExp('非常|不同|不過|不僅|不但|不斷|無線|無論|未來|區別|分別|特別|性別|類別|差別|個別|否則');
final _negation = RegExp(r"[不沒没無无非未別勿否]|\b(?:not|no|never|cannot|without)\b|n't\b");

/// Opposite directions that share the rest of the sentence.
const _directions = [
  '增加', '減少', '增大', '減小', '變大', '變小', '上升', '下降', '升高', '降低', '提高', '正比', '反比', '吸熱', '放熱', //
  '變快', '變慢', '正相關', '負相關', 'increase', 'decrease', 'higher', 'lower',
];

/// Lower case, full-width folded to half-width, punctuation and runs of space as one space.
String normalizeAnswer(String text) {
  final b = StringBuffer();
  var n = 0;
  for (var r in text.runes) {
    if (n++ >= ClusterRules.maxChars) break;
    if (r >= 0xFF01 && r <= 0xFF5E) r -= 0xFEE0;
    if (r == 0x3000) r = 0x20;
    b.writeCharCode(r);
  }
  return b.toString().toLowerCase().replaceAll('’', "'").replaceAll(_separators, ' ').trim();
}

/// What two answers must agree on to be grouped automatically.
String answerSignature(String text) {
  final raw = text.toLowerCase().replaceAll('’', "'");
  final t = normalizeAnswer(text);
  final negated = _negation.hasMatch(raw.replaceAll(_notNegation, ''));
  // Numbers from the folded text, with the decimal point the folding turned into a space left out of the match.
  final folded = String.fromCharCodes(raw.runes.map((r) => r >= 0xFF01 && r <= 0xFF5E ? r - 0xFEE0 : r));
  final numbers = [for (final m in _number.allMatches(folded)) m[0]!]..sort();
  final directions = [
    for (final d in _directions)
      if (t.contains(d)) d,
  ];
  return '${negated ? '!' : ''}|${numbers.toSet().join(',')}|${directions.join(',')}';
}

/// The terms of one answer with their weight before IDF.
Map<String, double> answerTerms(String text) {
  final t = normalizeAnswer(text);
  final out = <String, double>{};
  for (final m in _word.allMatches(t)) {
    var w = m[0]!;
    if (_latinStop.contains(w)) continue;
    if (w.length > 3 && w.endsWith('s') && !w.endsWith('ss')) w = w.substring(0, w.length - 1);
    out[w] = 1;
  }
  for (final m in _han.allMatches(t)) {
    for (final part in m[0]!.split(_hanStop)) {
      final chars = part.runes.map(String.fromCharCode).toList();
      for (var i = 0; i < chars.length; i++) {
        out.putIfAbsent(chars[i], () => 0.35);
        if (i + 1 < chars.length) out[chars[i] + chars[i + 1]] = 1;
      }
    }
  }
  return out;
}

typedef _Vector = Map<String, double>;

double _dot(_Vector a, _Vector b) {
  if (a.length > b.length) return _dot(b, a);
  var s = 0.0;
  for (final e in a.entries) {
    final v = b[e.key];
    if (v != null) s += e.value * v;
  }
  return s;
}

/// The running sum of a group's vectors, with its length kept up to date.
class _Center {
  final _Vector sum = {};
  double _square = 0;

  void add(_Vector v, [double times = 1]) {
    for (final e in v.entries) {
      final old = sum[e.key] ?? 0;
      final next = old + e.value * times;
      sum[e.key] = next;
      _square += next * next - old * old;
    }
  }

  double similarity(_Vector unit) => _square <= 0 ? 0 : _dot(unit, sum) / math.sqrt(_square);
}

/// The groups of one question and the answers left on their own. The teacher's changes live here.
class ClusterBoard {
  ClusterBoard._();

  /// Groups [docs] from scratch. Each of [keywords] collects the answers containing it first.
  factory ClusterBoard.build(Iterable<ClusterDoc> docs, {List<String> keywords = const []}) {
    final board = ClusterBoard._()..keywords = [...keywords];
    board._index(docs);
    board._group();
    return board;
  }

  final Map<String, ClusterDoc> _docs = {};
  final Map<String, _Vector> _vectors = {};
  final Map<String, String> _signatures = {};

  final List<ClusterGroup> groups = [];

  /// The unclustered pool.
  final List<String> loose = [];
  List<String> keywords = [];

  /// Answers left out because there were more than [ClusterRules.maxDocs].
  int skipped = 0;

  /// The teacher has rearranged something: new answers are then added without undoing it.
  bool edited = false;
  int _nextKey = 1;

  int get total => _docs.length;
  double get looseRatio => total == 0 ? 0 : loose.length / total;

  ClusterDoc doc(String id) => _docs[id]!;

  ClusterGroup? group(int key) {
    for (final g in groups) {
      if (g.key == key) return g;
    }
    return null;
  }

  void _index(Iterable<ClusterDoc> docs) {
    _docs.clear();
    _vectors.clear();
    _signatures.clear();
    skipped = 0;
    for (final d in docs) {
      if (d.text.trim().isEmpty) continue;
      if (_docs.length >= ClusterRules.maxDocs) {
        skipped++;
        continue;
      }
      _docs[d.id] = d;
    }
    final terms = {for (final d in _docs.values) d.id: answerTerms(d.text)};
    final df = <String, int>{};
    for (final t in terms.values) {
      for (final k in t.keys) {
        df[k] = (df[k] ?? 0) + 1;
      }
    }
    final n = _docs.length;
    for (final e in terms.entries) {
      final v = {for (final t in e.value.entries) t.key: t.value * (math.log((n + 1) / (df[t.key]! + 1)) + 1)};
      final len = math.sqrt(v.values.fold(0.0, (s, x) => s + x * x));
      if (len > 0) v.updateAll((_, x) => x / len);
      _vectors[e.key] = v;
      _signatures[e.key] = answerSignature(_docs[e.key]!.text);
    }
  }

  void _group() {
    groups.clear();
    loose.clear();
    edited = false;
    final taken = <String>{};
    for (final k in keywords) {
      final needle = normalizeAnswer(k);
      if (needle.isEmpty) continue;
      final ids = [
        for (final d in _docs.values)
          if (!taken.contains(d.id) && normalizeAnswer(d.text).contains(needle)) d.id,
      ];
      if (ids.isEmpty) continue;
      taken.addAll(ids);
      groups.add(ClusterGroup(_nextKey++, ids, keyword: k));
    }
    final byKeyword = groups.length;

    // The same words said twice are one entry with a weight.
    final same = <String, List<String>>{};
    for (final d in _docs.values) {
      if (taken.contains(d.id)) continue;
      final text = normalizeAnswer(d.text);
      (same['${_signatures[d.id]}\n${text.isEmpty ? d.text.trim() : text}'] ??= []).add(d.id);
    }
    final entries = same.entries.toList();
    // Start from the answers with the most near neighbors, so a group forms around its typical wording and the
    // result does not depend on who answered first.
    final near = List<double>.filled(entries.length, 0);
    for (var i = 0; i < entries.length; i++) {
      final a = entries[i].value.first;
      near[i] += entries[i].value.length - 1;
      for (var j = i + 1; j < entries.length; j++) {
        final b = entries[j].value.first;
        if (_signatures[a] != _signatures[b]) continue;
        final s = _dot(_vectors[a]!, _vectors[b]!);
        if (s >= ClusterRules.join) {
          near[i] += s * entries[j].value.length;
          near[j] += s * entries[i].value.length;
        }
      }
    }
    final order = List<int>.generate(entries.length, (i) => i)
      ..sort((a, b) => near[a] != near[b] ? near[b].compareTo(near[a]) : entries[a].key.compareTo(entries[b].key));

    final made = <({String signature, _Center center, List<String> ids})>[];
    for (final i in order) {
      final ids = entries[i].value;
      final v = _vectors[ids.first]!;
      final signature = _signatures[ids.first]!;
      var best = -1;
      var score = ClusterRules.join;
      for (var c = 0; c < made.length; c++) {
        if (made[c].signature != signature) continue;
        final s = made[c].center.similarity(v);
        if (s >= score) {
          best = c;
          score = s;
        }
      }
      if (best < 0) {
        made.add((signature: signature, center: _Center(), ids: []));
        best = made.length - 1;
      }
      made[best].center.add(v, ids.length.toDouble());
      made[best].ids.addAll(ids);
    }
    for (final m in made) {
      if (m.ids.length < 2) {
        loose.addAll(m.ids);
      } else {
        groups.add(ClusterGroup(_nextKey++, m.ids));
      }
    }
    // Keyword groups first (the teacher's order), then the biggest.
    final auto = groups.sublist(byKeyword)..sort((a, b) => b.size != a.size ? b.size - a.size : a.key - b.key);
    groups.replaceRange(byKeyword, groups.length, auto);
  }

  /// Groups everything again with the current keywords, dropping the teacher's changes.
  void regroup() => _group();

  /// Takes a newer list of answers. An untouched board is simply grouped again; a rearranged one keeps its
  /// groups, drops answers that are gone and places new or rewritten ones in the closest group (else the pool).
  void sync(Iterable<ClusterDoc> docs) {
    final before = {for (final d in _docs.values) d.id: d.text};
    _index(docs);
    if (!edited) {
      final pinned = {
        for (final g in groups)
          if (g.pinned) ...g.ids,
      };
      _group();
      for (final g in groups) {
        // A pinned group stays pinned while most of it is still together.
        g.pinned = g.ids.where(pinned.contains).length * 2 > g.size;
      }
      return;
    }
    bool kept(String id) => _docs[id]?.text == before[id];
    for (final g in groups) {
      g.ids.removeWhere((id) => !kept(id));
    }
    loose.removeWhere((id) => !kept(id));
    groups.removeWhere((g) => g.ids.isEmpty);
    final placed = {...loose, for (final g in groups) ...g.ids};
    final fresh = [
      for (final id in _docs.keys)
        if (!placed.contains(id)) id,
    ];
    final centers = _centers();
    for (final id in fresh) {
      final g = _closest(id, centers, ClusterRules.join);
      if (g == null) {
        loose.add(id);
      } else {
        g.ids.add(id);
      }
    }
  }

  Map<int, _Center> _centers() => {for (final g in groups) g.key: _centerOf(g.ids)};

  _Center _centerOf(List<String> ids) {
    final c = _Center();
    for (final id in ids) {
      c.add(_vectors[id]!);
    }
    return c;
  }

  /// The most similar group that agrees with [id] on negation, numbers and direction.
  ClusterGroup? _closest(String id, Map<int, _Center> centers, double atLeast) {
    ClusterGroup? best;
    var score = atLeast;
    for (final g in groups) {
      if (!g.ids.any((o) => _signatures[o] == _signatures[id])) continue;
      final s = centers[g.key]!.similarity(_vectors[id]!);
      if (s >= score) {
        best = g;
        score = s;
      }
    }
    return best;
  }

  /// The answer closest to the middle of the group (ties: the shorter one).
  ClusterDoc representative(ClusterGroup g) {
    final center = _centerOf(g.ids);
    var best = g.ids.first;
    var score = -1.0;
    for (final id in g.ids) {
      final s = center.similarity(_vectors[id]!);
      if (s > score + 1e-9 || (s > score - 1e-9 && _docs[id]!.text.length < _docs[best]!.text.length)) {
        best = id;
        score = s;
      }
    }
    return _docs[best]!;
  }

  /// The words most members share, with how many use each. Single Han characters are left out.
  List<({String term, int count})> terms(ClusterGroup g, {int max = 4}) {
    final n = <String, int>{};
    for (final id in g.ids) {
      for (final t in _vectors[id]!.keys) {
        if (t.runes.length > 1) n[t] = (n[t] ?? 0) + 1;
      }
    }
    final out = [
      for (final e in n.entries)
        if (e.value > 1) (term: e.key, count: e.value),
    ]..sort((a, b) => b.count != a.count ? b.count - a.count : a.term.compareTo(b.term));
    return out.take(max).toList();
  }

  /// The group holds answers that differ in negation, numbers or direction (by a keyword or by the teacher):
  /// worth a second look before treating them alike.
  bool isMixed(ClusterGroup g) => g.ids.map((id) => _signatures[id]).toSet().length > 1;

  /// Puts every answer of [from] into [into].
  void merge(int from, int into) {
    final a = group(from);
    final b = group(into);
    if (a == null || b == null || a == b) return;
    b.ids.addAll(a.ids);
    b.pinned = a.pinned || b.pinned;
    groups.remove(a);
    edited = true;
  }

  /// Moves one answer to the group [to]; null = the unclustered pool.
  void move(String id, int? to) {
    if (!_docs.containsKey(id) || (to != null && group(to) == null)) return;
    _take(id);
    if (to == null) {
      loose.add(id);
    } else {
      group(to)!.ids.add(id);
    }
    groups.removeWhere((g) => g.ids.isEmpty);
    edited = true;
  }

  /// Splits one answer off into a group of its own, at the top so it is easy to fill.
  void split(String id) {
    if (!_docs.containsKey(id)) return;
    _take(id);
    groups.removeWhere((g) => g.ids.isEmpty);
    groups.insert(0, ClusterGroup(_nextKey++, [id]));
    edited = true;
  }

  void _take(String id) {
    loose.remove(id);
    for (final g in groups) {
      g.ids.remove(id);
    }
  }

  /// Sends each unclustered answer to its closest group; those sharing nothing with any group stay. Returns how
  /// many moved.
  int assignLoose() {
    final centers = _centers();
    var moved = 0;
    for (final id in [...loose]) {
      final g = _closest(id, centers, ClusterRules.assign);
      if (g == null) continue;
      loose.remove(id);
      g.ids.add(id);
      moved++;
    }
    if (moved > 0) edited = true;
    return moved;
  }

  void togglePin(int key) {
    final g = group(key);
    if (g != null) g.pinned = !g.pinned;
  }
}
