import '../live_socket.dart' show LiveEnvelope;
import 'codec.dart';

/// The three axes of the 30-second pulse (SDD §22.57) and their choices, in display order.
const pulseAxes = {
  'understanding': ['clear', 'partly', 'lost'],
  'pace': ['slow', 'ok', 'fast'],
  'volume': ['quiet', 'ok', 'loud'],
};

/// One ended pulse: class totals only.
class PulseResult {
  const PulseResult({required this.round, required this.responders, this.counts, this.alerts = const []});

  factory PulseResult.fromJson(Map<String, dynamic> j) => PulseResult(
    round: liveInt(j['round']),
    responders: liveInt(j['responders']),
    counts: j['counts'] is Map ? {for (final e in liveMap(j['counts']).entries) e.key: liveCounts(e.value)} : null,
    alerts: [for (final a in (j['alerts'] as List<dynamic>? ?? const [])) '$a'],
  );

  final int round;
  final int responders;

  /// Null: too few answered for a breakdown.
  final Map<String, Map<String, int>>? counts;

  /// `reteach`, `slow_down`, `speed_up`, `louder`, `quieter`.
  final List<String> alerts;

  /// Whole-percent share of [choice] on [axis]; null without a breakdown.
  int? share(String axis, String choice) =>
      counts == null || responders == 0 ? null : ((counts![axis]?[choice] ?? 0) * 100 / responders).round();
}

/// The 30-second pulse (SDD §22.57). Staff get [responders] and [results]; a student gets [answered].
class LivePulse {
  const LivePulse({this.round = 0, this.endsAt, this.responders = 0, this.answered = false, this.results = const []});

  factory LivePulse.fromJson(Map<String, dynamic> j) {
    final running = liveMap(j['running']);
    return LivePulse(
      round: liveInt(j['round']),
      endsAt: liveIntOrNull(running['ends_at']),
      responders: liveInt(running['responders']),
      answered: running['answered'] == true,
      results: [
        for (final r in (j['results'] as List<dynamic>? ?? const []))
          if (r is Map) PulseResult.fromJson(liveMap(r)),
      ],
    );
  }

  final int round;

  /// Null: none is running.
  final int? endsAt;
  final int responders;
  final bool answered;

  /// Ended pulses of this class, oldest first.
  final List<PulseResult> results;

  bool runningAt(int serverNow) => endsAt != null && endsAt! > serverNow;

  LivePulse copyWith({int? round, int? endsAt, bool clearEndsAt = false, int? responders, bool? answered}) => LivePulse(
    round: round ?? this.round,
    endsAt: clearEndsAt ? null : (endsAt ?? this.endsAt),
    responders: responders ?? this.responders,
    answered: answered ?? this.answered,
    results: results,
  );
}

/// Folds the 30-second pulse's events (SDD §22.57) into [p]: started (with its end), counted, or over.
LivePulse reducePulse(LivePulse p, LiveEnvelope e) {
  final d = e.data;
  switch (e.type) {
    case 'snapshot':
      return d['pulse'] is Map ? LivePulse.fromJson(liveMap(d['pulse'])) : const LivePulse();
    case 'pulse.state':
      final round = liveInt(d['round'], p.round);
      final same = round == p.round;
      return LivePulse(
        round: round,
        endsAt: liveIntOrNull(d['ends_at']),
        responders: same ? p.responders : 0,
        answered: same && p.answered,
        results: p.results,
      );
    case 'pulse.update':
      return liveInt(d['round'], -1) == p.round ? p.copyWith(responders: liveInt(d['responders'])) : p;
    case 'pulse.result':
      return LivePulse.fromJson(d);
    default:
      return p;
  }
}
