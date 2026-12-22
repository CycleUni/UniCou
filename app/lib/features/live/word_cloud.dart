import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';

/// One term of the cloud: how many answers used it.
class CloudTerm {
  const CloudTerm(this.text, this.count);
  final String text;
  final int count;

  @override
  bool operator ==(Object other) => other is CloudTerm && other.text == text && other.count == count;

  @override
  int get hashCode => Object.hash(text, count);

  @override
  String toString() => '$text×$count';
}

/// Open answers → word-cloud terms (T-LIVE-17, SDD §22.22), computed on the device: nothing new on the server.
///
/// Chinese has no spaces, so a run of Han characters is cut into overlapping two-character terms (bigrams),
/// skipping pairs with a particle (see [_hanStop]); Latin words are taken whole, minus common stop words. A
/// short answer with no spaces (≤ [wholeMax] characters, e.g. "machine learning" in Chinese) counts as one term as typed, the
/// usual shape of a "one word for…" prompt. Each answer counts a term once, so repeating a word in one
/// answer cannot inflate it.
class WordCloudTerms {
  WordCloudTerms._();

  static const wholeMax = 8;

  static final _han = RegExp(r'\p{Script=Han}+', unicode: true);
  static final _latin = RegExp(r"[\p{Script=Latin}\p{N}]+(?:'\p{Script=Latin}+)?", unicode: true);
  static final _space = RegExp(r'\s', unicode: true);
  static final _punct = RegExp(r'^[\p{P}\p{S}\s]+|[\p{P}\p{S}\s]+$', unicode: true);

  /// Han characters that make a bigram noise (particles, pronouns, copulas).
  static const _hanStop = '的了是在和與及也就都而這那嗎呢吧啊喔哦呀我你他她它們個之其或並被把讓給很';

  static const _latinStop = {
    'a', 'an', 'the', 'and', 'or', 'but', 'of', 'to', 'in', 'on', 'at', 'for', 'with', 'is', 'are', 'was', 'were', //
    'be', 'it', 'its', 'this', 'that', 'i', 'you', 'he', 'she', 'we', 'they', 'my', 'your', 'so', 'as', 'by', 'not',
    'do', 'does', 'did', 'have', 'has', 'had', 'can', 'will', 'just', 'very', 'from', 'if', 'than', 'then', 'there',
  };

  /// Terms of one answer (deduplicated).
  static Set<String> of(String answer) {
    final text = answer.trim().replaceAll(_punct, '');
    final out = <String>{};
    if (text.isEmpty) return out;
    if (!_space.hasMatch(text) && text.runes.length <= wholeMax) return out..add(text.toLowerCase());
    // Latin / digits: whole words.
    for (final m in _latin.allMatches(text.toLowerCase())) {
      final w = m[0]!;
      if (w.runes.length < 2 || _latinStop.contains(w)) continue;
      out.add(w);
    }
    for (final m in _han.allMatches(text)) {
      final run = m[0]!.runes.map(String.fromCharCode).toList();
      if (run.length == 1) continue;
      for (var i = 0; i + 1 < run.length; i++) {
        if (_hanStop.contains(run[i]) || _hanStop.contains(run[i + 1])) continue;
        out.add(run[i] + run[i + 1]);
      }
    }
    return out;
  }

  /// The [max] most used terms, most used first (ties: alphabetical, so the cloud is stable).
  static List<CloudTerm> count(Iterable<String> answers, {int max = 40}) {
    final n = <String, int>{};
    for (final a in answers) {
      for (final t in of(a)) {
        n[t] = (n[t] ?? 0) + 1;
      }
    }
    final terms = [for (final e in n.entries) CloudTerm(e.key, e.value)]
      ..sort((a, b) => b.count != a.count ? b.count.compareTo(a.count) : a.text.compareTo(b.text));
    return terms.take(max).toList();
  }
}

/// The cloud: sizes scale with use between [minSize] and [maxSize]; the biggest terms sit in the middle.
class WordCloud extends StatelessWidget {
  const WordCloud({super.key, required this.terms, this.minSize = 14, this.maxSize = 44, this.emptyText});
  final List<CloudTerm> terms;
  final double minSize;
  final double maxSize;
  final String? emptyText;

  /// Font size for [count] given the cloud's smallest and largest counts.
  static double sizeFor(int count, int lo, int hi, double minSize, double maxSize) =>
      hi == lo ? (minSize + maxSize) / 2 : minSize + (maxSize - minSize) * (count - lo) / (hi - lo);

  /// Biggest in the middle: alternate the ranked terms right and left of the center.
  static List<CloudTerm> arrange(List<CloudTerm> ranked) {
    final left = <CloudTerm>[];
    final right = <CloudTerm>[];
    for (var i = 0; i < ranked.length; i++) {
      (i.isEven ? right : left).add(ranked[i]);
    }
    return [...left.reversed, ...right];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final theme = Theme.of(context);
    if (terms.isEmpty) {
      return emptyText == null ? const SizedBox.shrink() : Text(emptyText!, key: const ValueKey('cloud-empty'));
    }
    final hi = terms.map((t) => t.count).reduce((a, b) => a > b ? a : b);
    final lo = terms.map((t) => t.count).reduce((a, b) => a < b ? a : b);
    final tones = [c.ink, c.brick, c.info, c.success, c.warning, c.inkSoft];
    // A screen reader gets the ranked list ("machine learning 12, algorithms 9, …"), not forty loose words in cloud order.
    return Semantics(
      container: true,
      label: [for (final t in terms.take(10)) '${t.text} ${t.count}'].join(', '),
      child: ExcludeSemantics(child: _cloud(theme, hi, lo, tones)),
    );
  }

  Widget _cloud(ThemeData theme, int hi, int lo, List<Color> tones) {
    return Wrap(
      key: const ValueKey('word-cloud'),
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 14,
      runSpacing: 6,
      children: [
        for (final t in arrange(terms))
          UTooltip(
            message: '${t.count}',
            child: Text(
              t.text,
              key: ValueKey('cloud-${t.text}'),
              style: theme.textTheme.bodyLarge?.copyWith(
                fontSize: sizeFor(t.count, lo, hi, minSize, maxSize),
                fontWeight: t.count == hi ? FontWeight.w700 : FontWeight.w500,
                color: tones[t.text.hashCode.abs() % tones.length],
                height: 1.1,
              ),
            ),
          ),
      ],
    );
  }
}
