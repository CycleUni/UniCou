import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// How sure a student is of an answer (SDD §22.49), as the API spells it.
const confidenceLevels = ['sure', 'unsure', 'guess'];

Map<String, dynamic>? _map(Object? v) => v is Map ? v.cast<String, dynamic>() : null;
List<Map<String, dynamic>> _list(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) e.cast<String, dynamic>(),
];
int _int(Object? v) => (v as num?)?.toInt() ?? 0;

/// One round's votes.
class VoteRound {
  const VoteRound({required this.answered, required this.counts, this.correct});

  factory VoteRound.fromJson(Map<String, dynamic> j) => VoteRound(
    answered: _int(j['answered']),
    counts: {for (final e in (_map(j['option_counts']) ?? const <String, dynamic>{}).entries) e.key: _int(e.value)},
    correct: (j['correct_count'] as num?)?.toInt(),
  );

  final int answered;
  final Map<String, int> counts;

  /// Null: the question has no key.
  final int? correct;

  int percentOf(String? optionId) => answered == 0 ? 0 : ((counts[optionId] ?? 0) * 100 / answered).round();
}

/// The four confidence × right/wrong cells.
class Quadrants {
  const Quadrants({this.sureCorrect = 0, this.sureWrong = 0, this.unsureCorrect = 0, this.unsureWrong = 0});

  factory Quadrants.fromJson(Map<String, dynamic> j) => Quadrants(
    sureCorrect: _int(j['sure_correct']),
    sureWrong: _int(j['sure_wrong']),
    unsureCorrect: _int(j['unsure_correct']),
    unsureWrong: _int(j['unsure_wrong']),
  );

  final int sureCorrect;
  final int sureWrong;
  final int unsureCorrect;
  final int unsureWrong;
}

class ConfidenceLevel {
  const ConfidenceLevel({required this.level, required this.keyed, required this.correct});

  factory ConfidenceLevel.fromJson(Map<String, dynamic> j) =>
      ConfidenceLevel(level: j['level'] as String? ?? '', keyed: _int(j['keyed']), correct: _int(j['correct']));

  final String level;
  final int keyed;
  final int correct;

  int? get percentRight => keyed == 0 ? null : (correct * 100 / keyed).round();
}

/// `GET /activities/{aid}/learning`.
class LearningReport {
  const LearningReport({
    this.supported = false,
    this.confidence = false,
    this.transferId,
    this.transferTitle,
    this.transferStatus,
    this.transferComparable = true,
    this.twoRounds = false,
    this.suppressed = false,
    this.first,
    this.second,
    this.transitions,
    this.revoted,
    this.verdict,
    this.quadrants,
    this.transfer,
  });

  factory LearningReport.fromJson(Map<String, dynamic> j) {
    final settings = _map(j['settings']) ?? const <String, dynamic>{};
    final transfer = _map(settings['transfer']);
    final result = _map(j['result']);
    final rounds = _map(result?['rounds']);
    final confidence = _map(result?['confidence']);
    final second = _map(rounds?['second']);
    final first = _map(rounds?['first']);
    final transitions = _map(rounds?['transitions']);
    final quadrants = _map(confidence?['quadrants']);
    return LearningReport(
      supported: j['supported'] == true,
      confidence: settings['confidence'] == true,
      transferId: transfer?['activity_id'] as String?,
      transferTitle: transfer?['title'] as String?,
      transferStatus: transfer?['status'] as String?,
      transferComparable: transfer?['comparable'] != false,
      twoRounds: j['two_rounds'] == true,
      suppressed: j['suppressed'] == true,
      first: first == null ? null : VoteRound.fromJson(first),
      second: second == null ? null : VoteRound.fromJson(second),
      transitions: transitions == null ? null : {for (final e in transitions.entries) e.key: _int(e.value)},
      revoted: (rounds?['revoted'] as num?)?.toInt(),
      verdict: result?['verdict'] as String?,
      quadrants: quadrants == null ? null : Quadrants.fromJson(quadrants),
      transfer: j['transfer_result'] is Map ? TransferResult.fromJson(_map(j['transfer_result'])!) : null,
    );
  }

  final bool supported;
  final bool confidence;
  final String? transferId;
  final String? transferTitle;
  final String? transferStatus;
  final bool transferComparable;
  final bool twoRounds;

  /// Anonymous with too few answers: no breakdown.
  final bool suppressed;
  final VoteRound? first;
  final VoteRound? second;
  final Map<String, int>? transitions;

  /// Null on an anonymous question that is still open (the server holds it back until the close).
  final int? revoted;
  final String? verdict;
  final Quadrants? quadrants;
  final TransferResult? transfer;
}

/// First vote → second vote → the transfer question, over the same students.
class TransferResult {
  const TransferResult({
    required this.matched,
    this.firstCorrect,
    required this.secondCorrect,
    required this.transferCorrect,
    required this.conformityBase,
    required this.conformityWrong,
  });

  factory TransferResult.fromJson(Map<String, dynamic> j) => TransferResult(
    matched: _int(j['matched']),
    firstCorrect: (j['first_correct'] as num?)?.toInt(),
    secondCorrect: _int(j['second_correct']),
    transferCorrect: _int(j['transfer_correct']),
    conformityBase: _int(_map(j['conformity'])?['base']),
    conformityWrong: _int(_map(j['conformity'])?['wrong']),
  );

  final int matched;
  final int? firstCorrect;
  final int secondCorrect;
  final int transferCorrect;
  final int conformityBase;
  final int conformityWrong;
}

class OverconfidentItem {
  const OverconfidentItem({required this.title, required this.prompt, required this.share, required this.concepts});

  factory OverconfidentItem.fromJson(Map<String, dynamic> j) => OverconfidentItem(
    title: j['activity_title'] as String? ?? '',
    prompt: j['prompt'] as String? ?? '',
    share: (j['share'] as num?)?.toDouble() ?? 0,
    concepts: [for (final c in (j['concepts'] as List<dynamic>? ?? const [])) '$c'],
  );

  final String title;
  final String prompt;
  final double share;
  final List<String> concepts;
}

class ReviewDue {
  const ReviewDue({required this.activityId, required this.title, required this.reason, required this.dueAt});

  factory ReviewDue.fromJson(Map<String, dynamic> j) => ReviewDue(
    activityId: j['activity_id'] as String? ?? '',
    title: j['activity_title'] as String? ?? '',
    reason: j['reason'] as String? ?? '',
    dueAt: _int(j['due_at']),
  );

  final String activityId;
  final String title;

  /// `sure_wrong` / `unsure_correct`.
  final String reason;
  final int dueAt;
}

/// `GET /courses/{cid}/calibration` (staff) and `…/my-calibration` (student).
class Calibration {
  const Calibration({
    this.answered = 0,
    this.available = true,
    this.enough = true,
    this.levels = const [],
    this.overconfident = const [],
    this.reviews = const [],
  });

  factory Calibration.fromJson(Map<String, dynamic> j) => Calibration(
    answered: _int(j['answered']),
    available: j['available'] != false,
    enough: j['status'] != 'insufficient_data',
    levels: [for (final l in _list(j['levels'])) ConfidenceLevel.fromJson(l)],
    overconfident: [for (final o in _list(j['overconfident'])) OverconfidentItem.fromJson(o)],
    reviews: [for (final r in _list(j['reviews'])) ReviewDue.fromJson(r)],
  );

  final int answered;

  /// False: the course does not let students look back.
  final bool available;
  final bool enough;
  final List<ConfidenceLevel> levels;
  final List<OverconfidentItem> overconfident;
  final List<ReviewDue> reviews;
}

/// SDD §22.57.2: the one suggestion for a stopped question. Class totals only.
class DecisionCard {
  const DecisionCard({
    required this.recommendation,
    required this.confidence,
    required this.joined,
    required this.answered,
    this.lowParticipation = false,
    this.correctRate,
    this.nonresponseRate,
    this.distractorId,
    this.distractorRate,
    this.clustered = false,
    this.sureWrong,
    this.thresholds = '',
    this.teacherAction,
    this.chosenAction,
    this.overrideReason,
    this.canDiscuss = false,
    this.verifyTitle,
  });

  factory DecisionCard.fromJson(Map<String, dynamic> j) {
    final distractor = _map(j['distractor']);
    final actions = _map(j['actions']);
    return DecisionCard(
      recommendation: j['recommendation'] as String? ?? 'insufficient',
      confidence: j['confidence'] as String? ?? 'insufficient',
      joined: _int(j['joined']),
      answered: _int(j['answered']),
      lowParticipation: j['low_participation'] == true,
      correctRate: (j['correct_rate'] as num?)?.toDouble(),
      nonresponseRate: (j['nonresponse_rate'] as num?)?.toDouble(),
      distractorId: distractor?['option_id'] as String?,
      distractorRate: (distractor?['rate'] as num?)?.toDouble(),
      clustered: distractor?['clustered'] == true,
      sureWrong: (j['sure_wrong'] as num?)?.toInt(),
      thresholds: j['thresholds_version'] as String? ?? '',
      teacherAction: j['teacher_action'] as String?,
      chosenAction: j['chosen_action'] as String?,
      overrideReason: j['override_reason'] as String?,
      canDiscuss: actions?['discuss'] == true,
      verifyTitle: _map(actions?['verify'])?['title'] as String?,
    );
  }

  /// `advance`, `discuss`, `reteach`, `insufficient`.
  final String recommendation;
  final String confidence;
  final int joined;
  final int answered;
  final bool lowParticipation;
  final double? correctRate;
  final double? nonresponseRate;
  final String? distractorId;
  final double? distractorRate;
  final bool clustered;
  final int? sureWrong;
  final String thresholds;

  /// `accepted`, `changed`, `ignored`; null: not acted on yet.
  final String? teacherAction;
  final String? chosenAction;
  final String? overrideReason;
  final bool canDiscuss;

  /// Null: no verification question is linked (or it has already been played).
  final String? verifyTitle;
}

/// For a verification question: whether the wrong idea is gone. A null [verdict] means it is still running.
class RepairResult {
  const RepairResult({this.verdict, this.correctRate, this.clusterRate});

  factory RepairResult.fromJson(Map<String, dynamic> j) => RepairResult(
    verdict: j['verdict'] as String?,
    correctRate: (j['correct_rate'] as num?)?.toDouble(),
    clusterRate: (j['cluster_rate'] as num?)?.toDouble(),
  );

  final String? verdict;
  final double? correctRate;
  final double? clusterRate;
}

typedef DecisionView = ({DecisionCard? card, RepairResult? repair});

DecisionView _decisionView(Map<String, dynamic> j) => (
  card: _map(j['card']) == null ? null : DecisionCard.fromJson(_map(j['card'])!),
  repair: _map(j['repair']) == null ? null : RepairResult.fromJson(_map(j['repair'])!),
);

class TransferSuggestion {
  const TransferSuggestion({required this.activityId, required this.title, this.sharedMisconceptions = 0, this.sharedTags = 0});

  factory TransferSuggestion.fromJson(Map<String, dynamic> j) => TransferSuggestion(
    activityId: j['activity_id'] as String? ?? '',
    title: j['title'] as String? ?? '',
    sharedMisconceptions: _int(j['shared_misconceptions']),
    sharedTags: _int(j['shared_tags']),
  );

  final String activityId;
  final String title;
  final int sharedMisconceptions;
  final int sharedTags;
}

/// Peer instruction, transfer checks and confidence calibration (SDD §22.49), and the decision card (§22.57.2).
class LearningRepository {
  LearningRepository(this._api);
  final ApiClient _api;

  Future<LearningReport> report(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/learning');
    return LearningReport.fromJson(res.data!);
  });

  Future<void> setConfidence(String aid, bool on) => apiCall(() async {
    await _api.dio.put<Map<String, dynamic>>('/activities/$aid/learning', data: {'confidence': on});
  });

  /// Null unlinks.
  Future<void> setTransfer(String aid, String? transferId) => apiCall(() async {
    await _api.dio.put<Map<String, dynamic>>('/activities/$aid/learning', data: {'transfer_activity_id': transferId});
  });

  Future<void> startDiscussion(String aid, {required int seconds}) => apiCall(() async {
    await _api.dio.post<Map<String, dynamic>>('/activities/$aid/rounds', data: {'action': 'discuss', 'discussion_sec': seconds});
  });

  Future<void> endDiscussion(String aid) => apiCall(() async {
    await _api.dio.post<Map<String, dynamic>>('/activities/$aid/rounds', data: {'action': 'revote'});
  });

  /// Ends [aid] without showing its answer and opens the linked question.
  Future<String> pushTransfer(String aid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/transfer/push', data: const <String, Object?>{});
    return res.data!['activity_id'] as String;
  });

  Future<DecisionView> decision(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/decision');
    return _decisionView(res.data!);
  });

  /// Stops taking answers (the question stays up) and computes the card.
  Future<DecisionView> takeDecision(String aid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/decision', data: const <String, Object?>{});
    return _decisionView(res.data!);
  });

  /// `discuss`, `verify`, `advance` or `ignore`.
  Future<void> actOnDecision(String aid, String action) => apiCall(() async {
    await _api.dio.post<Map<String, dynamic>>('/activities/$aid/decision/action', data: {'action': action});
  });

  Future<void> overrideReason(String aid, String reason) => apiCall(() async {
    await _api.dio.put<Map<String, dynamic>>('/activities/$aid/decision/reason', data: {'reason': reason});
  });

  Future<List<TransferSuggestion>> transferSuggestions(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/transfer/suggestions');
    return [for (final s in _list(res.data!['suggestions'])) TransferSuggestion.fromJson(s)];
  });

  Future<Calibration> course(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/calibration');
    return Calibration.fromJson(res.data!);
  });

  Future<Calibration> mine(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/my-calibration');
    return Calibration.fromJson(res.data!);
  });
}

final learningRepositoryProvider = Provider<LearningRepository>((ref) => LearningRepository(ref.watch(apiClientProvider)));
