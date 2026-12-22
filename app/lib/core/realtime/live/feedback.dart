import '../live_socket.dart' show LiveEnvelope;
import 'codec.dart';

/// Class feedback choices (D-17, SDD §22.18), in display order.
const feedbackChoices = ['ok', 'lost', 'fast', 'slow'];

/// One minute of the feedback trend: the shares after that minute's last change.
class FeedbackPoint {
  const FeedbackPoint({required this.at, required this.counts});
  factory FeedbackPoint.fromJson(Map<String, dynamic> j) => FeedbackPoint(at: liveInt(j['at']), counts: liveCounts(j['counts']));
  final int at;
  final Map<String, int> counts;
}

/// Class feedback (T-FBK-03, S-FBK-02; SDD §22.18). Staff get [counts] / [trend]; a student gets [mine].
class LiveFeedback {
  const LiveFeedback({
    this.open = false,
    this.openedAt,
    this.round = 0,
    this.counts = const {},
    this.responders = 0,
    this.trend = const [],
    this.mine,
    this.mineExpiresAt,
  });

  factory LiveFeedback.fromJson(Map<String, dynamic> j) {
    final mine = liveMap(j['mine']);
    return LiveFeedback(
      open: j['open'] == true,
      openedAt: liveIntOrNull(j['opened_at']),
      round: liveInt(j['round']),
      counts: liveCounts(j['counts']),
      responders: liveInt(j['responders']),
      trend: [
        for (final p in (j['trend'] as List<dynamic>? ?? const []))
          if (p is Map) FeedbackPoint.fromJson(liveMap(p)),
      ],
      mine: mine['choice'] as String?,
      mineExpiresAt: liveIntOrNull(mine['expires_at']),
    );
  }

  final bool open;
  final int? openedAt;
  final int round;
  final Map<String, int> counts;

  /// Students with a current choice: the denominator of every share.
  final int responders;
  final List<FeedbackPoint> trend;

  /// The student's own current choice (null: none, or it expired at [mineExpiresAt]).
  final String? mine;
  final int? mineExpiresAt;

  int count(String choice) => counts[choice] ?? 0;

  /// Whole-percent share of [choice] among [responders].
  int share(String choice) => responders == 0 ? 0 : (count(choice) * 100 / responders).round();

  /// [mine] unless it has expired by [serverNow].
  String? mineAt(int serverNow) => mine != null && (mineExpiresAt == null || mineExpiresAt! > serverNow) ? mine : null;

  /// Optimistic switch flip (the response / push then confirms it; a failure restores the old copy).
  LiveFeedback copyWith({bool? open, int? openedAt, bool clearCounts = false}) => LiveFeedback(
    open: open ?? this.open,
    openedAt: openedAt ?? this.openedAt,
    round: round,
    counts: clearCounts ? const {} : counts,
    responders: clearCounts ? 0 : responders,
    trend: clearCounts ? const [] : trend,
    mine: clearCounts ? null : mine,
    mineExpiresAt: clearCounts ? null : mineExpiresAt,
  );

  LiveFeedback withMine(String? choice, int? expiresAt) => LiveFeedback(
    open: open,
    openedAt: openedAt,
    round: round,
    counts: counts,
    responders: responders,
    trend: trend,
    mine: choice,
    mineExpiresAt: choice == null ? null : expiresAt,
  );
}

/// Folds class-feedback events (SDD §22.18) into [f]: switched on / off or a new round (a new round clears every
/// choice), a new trend point, or my own choice.
LiveFeedback reduceFeedback(LiveFeedback f, LiveEnvelope e) {
  final d = e.data;
  switch (e.type) {
    case 'snapshot':
      return d['feedback'] is Map ? LiveFeedback.fromJson(liveMap(d['feedback'])) : const LiveFeedback();
    case 'feedback.state':
      final open = d['open'] == true;
      final round = liveInt(d['round'], f.round);
      final sameRound = open && f.open && round == f.round;
      final reopened = open && !f.open;
      return LiveFeedback(
        open: open,
        openedAt: liveIntOrNull(d['opened_at']),
        round: round,
        counts: sameRound ? f.counts : const {},
        responders: sameRound ? f.responders : 0,
        trend: open && !reopened ? f.trend : const [],
        mine: sameRound ? f.mine : null,
        mineExpiresAt: sameRound ? f.mineExpiresAt : null,
      );
    case 'feedback.update':
      final point = d['point'] is Map ? FeedbackPoint.fromJson(liveMap(d['point'])) : null;
      final trend = [
        for (final p in f.trend)
          if (point == null || p.at != point.at) p,
        ?point,
      ]..sort((a, b) => a.at.compareTo(b.at));
      return LiveFeedback(
        open: f.open,
        openedAt: f.openedAt,
        round: liveInt(d['round'], f.round),
        counts: liveCounts(d['counts']),
        responders: liveInt(d['responders']),
        trend: trend,
      );
    case 'feedback.mine':
      if (liveInt(d['round'], -1) != f.round) return f;
      final mine = liveMap(d['mine']);
      return f.withMine(mine['choice'] as String?, liveIntOrNull(mine['expires_at']));
    default:
      return f;
  }
}
