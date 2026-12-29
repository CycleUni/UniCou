import '../live_socket.dart';
import '../live_state.dart';

/// States of a student's exam window in which they may write.
const _writing = {'class', 'extended', 'makeup'};

/// Activity runs: snapshot, open / update / close / settle / reset, stats, answers, peer review and exam window
/// signals (they patch the student's own copy of the exam).
LiveState reduceActivities(LiveState s, LiveEnvelope e) {
  final d = e.data;
  Map<String, LiveActivity> act([void Function(Map<String, LiveActivity>)? f]) {
    final m = Map<String, LiveActivity>.of(s.activities);
    f?.call(m);
    return m;
  }

  final actId = d['activity_id'] as String?;
  switch (e.type) {
    case 'snapshot':
      final activities = {
        for (final a in (d['activities'] as List<dynamic>? ?? const []))
          if (a is Map) (a['activity_id'] as String): LiveActivity.fromJson(liveMap(a)),
      };
      // Settlement tracking follows the snapshot (the degraded-poll path): closing / flushing is
      // pending, flush_failed is failed, open again clears it, and a tracked activity the snapshot
      // no longer carries settled while this device was away — lists re-read their rows. An entry
      // whose close request is still in flight is left alone: the snapshot may predate it.
      final settlements = {...s.settlements};
      var settledWhileAway = false;
      for (final a in activities.values) {
        final key = EntitySettlement.settlementKey('activity', a.id);
        final cur = settlements[key];
        if (cur?.inFlight == true) continue;
        if (a.phase == 'flush_failed') {
          settlements[key] = (cur ?? EntitySettlement(startedAtMs: e.ts, kind: 'activity', id: a.id, title: a.title)).copyWith(
            failed: true,
            clearError: true,
            title: a.title.isEmpty ? null : a.title,
          );
        } else if (a.isSettling) {
          settlements.putIfAbsent(key, () => EntitySettlement(startedAtMs: e.ts, kind: 'activity', id: a.id, title: a.title));
        } else if (a.isOpen) {
          settlements.remove(key);
        }
      }
      for (final entry in settlements.entries.toList()) {
        if (entry.value.kind == 'activity' && !activities.containsKey(entry.value.id) && entry.value.inFlight != true) {
          settlements.remove(entry.key);
          settledWhileAway = true;
        }
      }
      return s.copyWith(
        activities: activities,
        settlements: settlements,
        settledRevision: settledWhileAway ? s.settledRevision + 1 : null,
        closedRevision: settledWhileAway ? s.closedRevision + 1 : null,
      );
    case 'activity.opened' when actId != null:
      final opened = LiveActivity.fromJson({...d, 'opened_at': e.ts}, phase: 'open');
      return s.copyWith(
        activities: act((m) => m[actId] = opened),
        settledRevision: s.settledRevision + 1,
        lastActivityChange: ActivityChange(
          activityId: actId,
          opened: true,
          title: opened.title,
          kind: opened.kind,
          serial: (s.lastActivityChange?.serial ?? 0) + 1,
        ),
        settled: s.settled.containsKey(actId) ? ({...s.settled}..remove(actId)) : null,
        settlements: s.settlementFor('activity', actId) == null
            ? null
            : ({...s.settlements}..remove(EntitySettlement.settlementKey('activity', actId))),
      );
    case 'activity.updated' when actId != null:
      final cur = s.activities[actId];
      if (cur == null) return s;
      // SDD §22.32.3: a student's copy of an exam carries their window, and reads `closed` / `time_up` once their time
      // is over while others still write. Other activities keep their phase from the open / close events.
      // A full state can also report the settling phase (closing / flushing / flush_failed).
      final phase = d['phase'] as String?;
      final settleKey = EntitySettlement.settlementKey('activity', actId);
      final settlements = switch (phase) {
        'flush_failed' => {
          ...s.settlements,
          settleKey: (s.settlements[settleKey] ?? EntitySettlement(startedAtMs: e.ts, kind: 'activity', id: actId, title: cur.title))
              .copyWith(failed: true, clearError: true),
        },
        'closing' || 'flushing' when !s.settlements.containsKey(settleKey) => {
          ...s.settlements,
          settleKey: EntitySettlement(startedAtMs: e.ts, kind: 'activity', id: actId, title: cur.title),
        },
        _ => null,
      };
      final mine = d['my_window'] is Map ? liveMap(d['my_window']) : null;
      final timeUp = cur.isExam && d['ended_reason'] == 'time_up' && d['phase'] is String;
      // More time for a student whose own time was over: they write again.
      final again =
          cur.isExam &&
          !timeUp &&
          phase == 'open' &&
          cur.phase == 'closed' &&
          cur.endedReason == 'time_up' &&
          _writing.contains(mine?['state']);
      return s.copyWith(
        activities: act(
          (m) => m[actId] = cur.copyWith(
            phase: timeUp ? d['phase'] as String : (settlingPhases.contains(phase) || again ? phase : null),
            endedReason: timeUp ? 'time_up' : null,
            clearEndedReason: again,
            endsAt: liveIntOrNull(d['ends_at']),
            allowRevise: cur.isExam ? false : d['allow_revise'] as bool?,
            revealed: d['revealed'] as bool?,
            showNames: d['show_names'] as bool?,
            items: d['items'] is List
                ? [for (final i in d['items'] as List<dynamic>) liveMap(i)]
                : timeUp && cur.review == 'score'
                ? const []
                : null,
            sebLocked: d['items'] is List ? d['seb_locked'] == true : null,
            myWindowState: mine?['state'] as String?,
            myEndsAt: liveIntOrNull(d['my_ends_at']),
            clearMyEndsAt: mine != null && d['my_ends_at'] == null,
            // SDD §22.49: a full state (it has `allow_revise`) says whether confidence is on; starting the discussion
            // drops the question's countdown.
            confidence: d.containsKey('allow_revise') ? d['confidence'] == true : null,
            reason: d.containsKey('allow_revise') ? d['reason'] == true : null,
            discussionEndsAt: LiveActivity.parseDiscussionEnd(d),
            held: d.containsKey('allow_revise') ? d['held'] == true : null,
            clearEndsAt: (d['two_round'] is Map || d['held'] == true) && d['ends_at'] == null,
            myCorrect: LiveActivity.parseMarks(d['my_correct']),
            handedIn: d['handed_in'] as bool?,
            time: d['timing'] is String
                ? (
                    timing: d['timing'] as String,
                    durationSec: liveIntOrNull(d['duration_sec']),
                    latestEndAt: liveIntOrNull(d['latest_end_at']),
                  )
                : null,
          ),
        ),
        settlements: settlements,
      );
    case 'activity.closed' when actId != null:
      final cur = s.activities[actId];
      if (cur == null) return s;
      return s.copyWith(
        activities: act((m) => m[actId] = cur.copyWith(phase: 'closing')),
        // Track the settlement even when another device stopped it: the question list row shows
        // as settling until `activity.settled` clears it. A failed entry stays failed until a retry.
        settlements: s.settlementFor('activity', actId) != null
            ? null
            : {
                ...s.settlements,
                EntitySettlement.settlementKey('activity', actId): EntitySettlement(
                  startedAtMs: e.ts,
                  kind: 'activity',
                  id: actId,
                  title: cur.title,
                ),
              },
      );
    // The flush has been retrying past the server's limit (staff only): the row offers a retry
    // instead of spinning on settling. A later `activity.settled` still clears it.
    case 'activity.settle_delayed' when actId != null:
      final key = EntitySettlement.settlementKey('activity', actId);
      final cur =
          s.settlements[key] ?? EntitySettlement(startedAtMs: e.ts, kind: 'activity', id: actId, title: s.activities[actId]?.title ?? '');
      return s.copyWith(settlements: {...s.settlements, key: cur.copyWith(failed: true, clearError: true)});
    case 'activity.settled' when actId != null:
      final cur = s.activities[actId];
      final items = d['items'] is List ? [for (final i in d['items'] as List<dynamic>) liveMap(i)] : null;
      final last = cur?.copyWith(
        phase: 'closed',
        revealed: d['revealed'] as bool?,
        items: items,
        sebLocked: items != null ? d['seb_locked'] == true : null,
        stats: d['stats'] is Map ? liveMap(d['stats']) : null,
        myCorrect: LiveActivity.parseMarks(d['my_correct']),
      );
      return s.copyWith(
        activities: act((m) => m.remove(actId)),
        settledRevision: s.settledRevision + 1,
        closedRevision: s.closedRevision + 1,
        lastActivityChange: ActivityChange(
          activityId: actId,
          opened: false,
          title: cur?.title,
          kind: cur?.kind,
          serial: (s.lastActivityChange?.serial ?? 0) + 1,
        ),
        settled: last == null ? null : keepNewestSettled({...s.settled}..remove(actId), actId, last),
        settlements: s.settlementFor('activity', actId) == null
            ? null
            : ({...s.settlements}..remove(EntitySettlement.settlementKey('activity', actId))),
      );
    case 'activity.reset' when actId != null:
      final cur = s.activities[actId];
      return cur == null
          ? s
          : s.copyWith(
              activities: act(
                (m) => m[actId] = cur.copyWith(
                  runNo: liveInt(d['run_no'], cur.runNo),
                  mine: const {},
                  clearStats: true,
                  submissionRev: 0,
                  answeredCount: 0,
                ),
              ),
            );
    case 'stats.update' when actId != null:
      final cur = s.activities[actId];
      // After reveal staff get the de-identified student copy right after their own: keep theirs.
      final staffCopy = cur?.stats != null && cur!.stats!['audience'] == null && cur.stats!['run_no'] == d['run_no'];
      return cur == null || (d['audience'] == 'students' && staffCopy)
          ? s
          : s.copyWith(
              activities: act(
                (m) => m[actId] = cur.copyWith(
                  stats: d,
                  answeredCount: liveIntOrNull(d['answered_count']),
                  rosterCount: liveIntOrNull(d['roster_count']),
                ),
              ),
            );
    // What students hear while the key is hidden: how many have answered, nothing else.
    case 'stats.count' when actId != null:
      final cur = s.activities[actId];
      return cur == null || liveInt(d['run_no'], cur.runNo) != cur.runNo
          ? s
          : s.copyWith(
              activities: act(
                (m) => m[actId] = cur.copyWith(
                  answeredCount: liveIntOrNull(d['answered_count']),
                  rosterCount: liveIntOrNull(d['roster_count']),
                ),
              ),
            );
    case 'answer.accepted' when actId != null:
      final cur = s.activities[actId];
      return cur == null
          ? s
          : s.copyWith(
              activities: act(
                (m) => m[actId] = cur.copyWith(
                  mine: {...cur.mine, '${d['item_id']}': liveInt(d['rev'])},
                  // Nobody answers during the discussion, so an answer after it is the second vote.
                  revoted: cur.discussionEndsAt != null ? true : null,
                ),
              ),
            );
    case 'submission.accepted' when actId != null:
      final cur = s.activities[actId];
      return cur == null
          ? s
          : s.copyWith(
              activities: act(
                (m) => m[actId] = cur.copyWith(
                  submissionRev: liveInt(d['rev'], cur.submissionRev + 1),
                  // Handed in, this exam shows its questions no more.
                  items: cur.isExam && cur.review == 'score' ? const [] : null,
                ),
              ),
            );
    // M5-F05: groups open for rating (all), and a review sent from my other device (key only).
    case 'peer.targets' when actId != null:
      final cur = s.activities[actId];
      return cur == null
          ? s
          : s.copyWith(
              activities: act((m) => m[actId] = cur.copyWith(peer: {...?cur.peer, 'targets': d['targets'], 'group_ids': d['group_ids']})),
            );
    case 'peer.reviewed' when actId != null:
      final cur = s.activities[actId];
      final reviewed = [for (final k in (cur?.peer?['reviewed'] as List<dynamic>? ?? const [])) '$k'];
      final key = d['target_key'] as String?;
      return cur == null || key == null || reviewed.contains(key)
          ? s
          : s.copyWith(
              activities: act(
                (m) => m[actId] = cur.copyWith(
                  peer: {
                    ...?cur.peer,
                    'reviewed': [...reviewed, key],
                  },
                ),
              ),
            );
    case 'exam.submitted' when actId != null:
      final cur = s.activities[actId];
      return cur == null || liveInt(d['run_no'], cur.runNo) != cur.runNo
          ? s
          : s.copyWith(activities: act((m) => m[actId] = cur.copyWith(submittedCount: liveInt(d['submitted_count']))));
    // T-EXAM-14: a window changed or a make-up began (staff: anyone's; a student: their own). Pages re-read.
    case 'exam.window' when actId != null && d['user_id'] is String:
      final prev = s.examWindows[actId];
      final sig = ExamWindowSignal(
        userId: d['user_id'] as String,
        runNo: liveInt(d['run_no'], 1),
        state: d['state'] as String?,
        myEndsAt: liveIntOrNull(d['my_ends_at']),
        serial: (prev?.serial ?? 0) + 1,
      );
      // A student's own copy of the exam (only theirs carries a window): open again, or over for them.
      final cur = s.activities[actId];
      final mineNow = cur != null && cur.myWindowState != null && sig.state != null;
      final writing = _writing.contains(sig.state);
      return s.copyWith(
        examWindows: {...s.examWindows, actId: sig},
        activities: mineNow
            ? act(
                (m) => m[actId] = cur.copyWith(
                  myWindowState: sig.state,
                  myEndsAt: sig.myEndsAt,
                  clearMyEndsAt: sig.myEndsAt == null,
                  phase: writing ? 'open' : (cur.phase == 'open' ? 'closed' : null),
                  endedReason: writing || cur.phase != 'open' ? null : 'time_up',
                  clearEndedReason: writing,
                ),
              )
            : null,
      );
    default:
      return s;
  }
}
