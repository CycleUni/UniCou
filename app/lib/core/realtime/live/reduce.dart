import '../live_socket.dart';
import '../live_state.dart';

/// Pure fold of one server message into the state (unit-tested without sockets): each module owns its slice
/// (attendance, activities, draw, feedback, pulse, Q&A, monitor) and ignores the events that are not its own;
/// this only adds the connection-level bookkeeping of a snapshot.
LiveState reduceLive(LiveState s, LiveEnvelope e) {
  var n = e.type == 'snapshot' ? s.copyWith(synced: true, resyncRevision: s.synced ? s.resyncRevision + 1 : null) : s;
  if (e.type == 'roster.changed') n = n.copyWith(rosterRevision: n.rosterRevision + 1);
  n = reduceCourseChanged(n, e);
  n = reduceAttendance(n, e);
  n = reduceActivities(n, e);
  final draw = reduceDraw(n.lastDraw, e);
  final feedback = reduceFeedback(n.feedback, e);
  final pulse = reducePulse(n.pulse, e);
  final qa = reduceQa(n.qa, e);
  final monitor = reduceMonitor(n.monitor, e);
  return identical(draw, n.lastDraw) &&
          identical(feedback, n.feedback) &&
          identical(pulse, n.pulse) &&
          identical(qa, n.qa) &&
          identical(monitor, n.monitor)
      ? n
      : n.copyWith(lastDraw: draw, feedback: feedback, pulse: pulse, qa: qa, monitor: monitor);
}
