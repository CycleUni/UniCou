/// What a student may know of their score as soon as they handed in (`early_score`, only with the exam's
/// `score_on_submit`): the marks given so far, out of the whole paper, and how many answers still wait for the teacher.
class EarlyScore {
  const EarlyScore({required this.score, required this.max, this.pendingItems = 0});

  /// Null when the server sent none: the setting is off, nothing is handed in yet, or the results are published.
  static EarlyScore? fromJson(Object? v) => switch (v) {
    {'score': final num score, 'max': final num max} => EarlyScore(
      score: score.toDouble(),
      max: max.toDouble(),
      pendingItems: switch (v['pending_items']) {
        final num n => n.toInt(),
        _ => 0,
      },
    ),
    _ => null,
  };

  final double score;
  final double max;
  final int pendingItems;
}
