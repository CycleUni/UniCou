import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';

LiveEnvelope ev(String type, [Map<String, dynamic> data = const {}]) => LiveEnvelope(type: type, seq: 1, ts: 5, data: data);

void main() {
  group('module isolation', () {
    test('an event outside a module returns its slice unchanged (same instance)', () {
      const qa = LiveQa(open: true);
      const fb = LiveFeedback(open: true);
      const pulse = LivePulse(round: 2);
      final other = ev('attendance.opened', {'attendance_id': 'a1'});
      expect(identical(reduceQa(qa, other), qa), isTrue);
      expect(identical(reduceFeedback(fb, other), fb), isTrue);
      expect(identical(reducePulse(pulse, other), pulse), isTrue);
      expect(identical(reduceMonitor(const {}, other), const <String, LiveMonitor>{}), isTrue);
      expect(reduceDraw(null, other), isNull);
    });

    test('reduceLive leaves the other modules\' slices untouched', () {
      const s = LiveState(qa: LiveQa(open: true));
      final n = reduceLive(s, ev('pulse.state', {'round': 1, 'ends_at': 9}));
      expect(identical(n.qa, s.qa), isTrue);
      expect(n.pulse.round, 1);
    });
  });

  group('reduceQa', () {
    test('state open then cleared drops the questions', () {
      var qa = reduceQa(const LiveQa(), ev('qa.state', {'open': true, 'opened_at': 3}));
      qa = reduceQa(qa, ev('qa.question', {'id': 'q1', 'text': 'x', 'created_at': 1, 'votes': 0}));
      expect(qa.questions.keys, ['q1']);
      qa = reduceQa(qa, ev('qa.state', {'open': true, 'cleared': true}));
      expect(qa.questions, isEmpty);
    });
  });

  group('reducePulse', () {
    test('a new round resets responders; update of another round is ignored', () {
      var p = reducePulse(const LivePulse(), ev('pulse.state', {'round': 1, 'ends_at': 10}));
      p = reducePulse(p, ev('pulse.update', {'round': 1, 'responders': 4}));
      expect(p.responders, 4);
      p = reducePulse(p, ev('pulse.update', {'round': 7, 'responders': 99}));
      expect(p.responders, 4);
      p = reducePulse(p, ev('pulse.state', {'round': 2, 'ends_at': 20}));
      expect(p.responders, 0);
      expect(p.round, 2);
    });
  });

  group('reduceFeedback', () {
    test('a new round clears counts; mine of a stale round is ignored', () {
      var f = reduceFeedback(const LiveFeedback(), ev('feedback.state', {'open': true, 'round': 1}));
      f = reduceFeedback(
        f,
        ev('feedback.update', {
          'round': 1,
          'counts': {'ok': 3},
          'responders': 3,
        }),
      );
      expect(f.counts['ok'], 3);
      final stale = reduceFeedback(
        f,
        ev('feedback.mine', {
          'round': 9,
          'mine': {'choice': 'ok'},
        }),
      );
      expect(identical(stale, f), isTrue);
      f = reduceFeedback(f, ev('feedback.state', {'open': true, 'round': 2}));
      expect(f.counts, isEmpty);
      expect(f.responders, 0);
    });
  });

  group('reduceDraw', () {
    test('serial grows with every draw', () {
      final a = reduceDraw(null, ev('draw.result', {'winner': 'u1'}));
      final b = reduceDraw(a, ev('draw.result', {'winner': 'u2'}));
      expect(a!.serial, 1);
      expect(b!.serial, 2);
      expect(b.data['winner'], 'u2');
    });
  });

  group('reduceMonitor', () {
    test('away tracks who left; a leave event clears the student and bumps rev', () {
      var m = reduceMonitor(const {}, ev('monitor.away', {'activity_id': 'x', 'user_id': 'u1', 'away': true, 'display_name': 'Ann'}));
      expect(m['x']!.away, {'u1': 'Ann'});
      m = reduceMonitor(m, ev('monitor.away', {'activity_id': 'x', 'user_id': 'u1', 'away': false}));
      expect(m['x']!.away, isEmpty);
      expect(m['x']!.rev, 0);
      m = reduceMonitor(
        m,
        ev('monitor.event', {
          'activity_id': 'x',
          'event': {'id': 'e1', 'user_id': 'u1', 'kind': 'leave', 'received_at': 1},
        }),
      );
      expect(m['x']!.rev, 1);
      expect(m['x']!.latest?.id, 'e1');
    });
  });

  group('reduceAttendance / reduceActivities', () {
    test('attendance opened and settled bump settledRevision; activities are untouched', () {
      final opened = reduceAttendance(const LiveState(), ev('attendance.opened', {'attendance_id': 'a1', 'status': 'open'}));
      expect(opened.attendance.keys, ['a1']);
      expect(opened.settledRevision, 1);
      final settled = reduceAttendance(opened, ev('attendance.settled', {'attendance_id': 'a1'}));
      expect(settled.attendance, isEmpty);
      expect(settled.settledRevision, 2);
      expect(identical(reduceActivities(settled, ev('attendance.settled', {'attendance_id': 'a1'})), settled), isTrue);
    });

    test('the bare counts students hear move the figures of that run and that sheet only', () {
      var s = reduceLive(const LiveState(), ev('activity.opened', {'activity_id': 'q1', 'run_no': 2, 'kind': 'question'}));
      s = reduceLive(s, ev('stats.count', {'activity_id': 'q1', 'run_no': 2, 'answered_count': 7, 'roster_count': 30}));
      expect((s.activities['q1']!.answeredCount, s.activities['q1']!.rosterCount), (7, 30));
      expect(s.activities['q1']!.stats, isNull, reason: 'a count, not a distribution');
      expect(
        identical(reduceLive(s, ev('stats.count', {'activity_id': 'q1', 'run_no': 1, 'answered_count': 30})).activities, s.activities),
        isTrue,
        reason: 'an earlier run',
      );
      // Asked again: everyone is out once more.
      s = reduceLive(s, ev('activity.reset', {'activity_id': 'q1', 'run_no': 3}));
      expect(s.activities['q1']!.answeredCount, 0);

      s = reduceLive(s, ev('attendance.opened', {'attendance_id': 'a1', 'ends_at': 9}));
      s = reduceLive(s, ev('attendance.count', {'attendance_id': 'a1', 'present': 12, 'roster': 30}));
      expect((s.attendance['a1']!.present, s.attendance['a1']!.roster), (12, 30));
      expect(reduceLive(s, ev('attendance.count', {'attendance_id': 'a2', 'present': 1, 'roster': 1})).attendance.keys, ['a1']);
    });

    test('a second snapshot bumps the resync revision', () {
      var s = reduceLive(const LiveState(), ev('snapshot'));
      expect(s.synced, isTrue);
      expect(s.resyncRevision, 0);
      s = reduceLive(s, ev('snapshot'));
      expect(s.resyncRevision, 1);
    });
  });
}
