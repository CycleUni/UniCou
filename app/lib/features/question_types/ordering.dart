/// Ordering questions (P1-31, SDD §22.59). The server shuffles the cards, checks the order and works out the
/// diagnosis; the App edits the steps, lets a student sort them and draws the results.
library;

int _int(Object? v) => v is num ? v.toInt() : 0;
List<Map<String, dynamic>> _maps(Object? v) => [
  for (final e in (v is List ? v : const <dynamic>[]))
    if (e is Map) Map<String, dynamic>.from(e),
];

/// POLICY.ORDERING_STEPS_MIN / MAX / STEP_MAX_CHARS.
const orderingMinSteps = 4;
const orderingMaxSteps = 6;
const orderingStepMaxChars = 200;

class OrderingStep {
  const OrderingStep({this.id = '', required this.text});

  static List<OrderingStep> listFromJson(Object? v) => [
    for (final s in _maps(v)) OrderingStep(id: s['id'] as String? ?? '', text: s['text'] as String? ?? ''),
  ];

  final String id;
  final String text;
}

/// The key: the steps in their correct order (null for students before reveal).
class OrderingSpec {
  const OrderingSpec({required this.steps, this.interchangeable = const []});

  static OrderingSpec? fromJson(Object? v) {
    if (v is! Map) return null;
    return OrderingSpec(
      steps: OrderingStep.listFromJson(v['steps']),
      interchangeable: [
        for (final n in (v['interchangeable'] is List ? v['interchangeable'] as List<dynamic> : const <dynamic>[])) _int(n),
      ],
    );
  }

  final List<OrderingStep> steps;

  /// Indexes of the neighbouring steps whose order among themselves does not matter.
  final List<int> interchangeable;

  String textOf(String id) => steps.where((s) => s.id == id).firstOrNull?.text ?? id;

  /// Ids are the server's to give: only the texts and the group go up.
  Map<String, Object> toJson() => {
    'steps': [
      for (final s in steps) {'text': s.text},
    ],
    'interchangeable': interchangeable,
  };
}

/// What the class did, worked out once answering stopped.
class OrderingDiagnosis {
  const OrderingDiagnosis({
    this.count = 0,
    this.steps = const [],
    this.reversedPairs = const [],
    this.exact = 0,
    this.near = 0,
    this.far = 0,
    this.partialCreditAvg,
  });

  static OrderingDiagnosis? fromJson(Object? v) {
    if (v is! Map) return null;
    final distance = v['distance'] is Map ? v['distance'] as Map : const <String, dynamic>{};
    return OrderingDiagnosis(
      count: _int(v['count']),
      steps: [
        for (final s in _maps(v['steps']))
          (id: s['id'] as String? ?? '', correct: _int(s['correct_count']), unsure: _int(s['unsure_count'])),
      ],
      reversedPairs: [
        for (final p in _maps(v['reversed_pairs']))
          (first: p['first_id'] as String? ?? '', second: p['second_id'] as String? ?? '', count: _int(p['count'])),
      ],
      exact: _int(distance['zero']),
      near: _int(distance['one_two']),
      far: _int(distance['three_plus']),
      partialCreditAvg: (v['partial_credit_avg'] as num?)?.toDouble(),
    );
  }

  final int count;

  /// In the key's order.
  final List<({String id, int correct, int unsure})> steps;

  /// At most three: neighbouring steps of the key most often the other way round.
  final List<({String first, String second, int count})> reversedPairs;

  /// Answers with 0, 1–2 and 3 or more pairs of steps in the wrong order.
  final int exact;
  final int near;
  final int far;

  /// A preview only (0–1), never a score.
  final double? partialCreditAvg;
}

/// [order] with the card at [from] moved to [to].
List<String> moveCard(List<String> order, int from, int to) {
  final next = [...order];
  next.insert(to, next.removeAt(from));
  return next;
}
