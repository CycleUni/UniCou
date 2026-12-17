import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';

LiveEnvelope ev(String type, [Map<String, dynamic> data = const {}, int ts = 0]) => LiveEnvelope(type: type, seq: 1, ts: ts, data: data);

const att = {
  'attendance_id': 'a1',
  'title': '第 1 週',
  'mode': 'gps',
  'opened_at': 1000,
  'on_time_until': 4000,
  'closes_at': 9000,
  'code_required': true,
};

void main() {
  test('snapshot replaces attendance and activities (staff counts / student mine)', () {
    final s = reduceLive(
      const LiveState(),
      ev('snapshot', {
        'server_now': 5,
        'attendance': [
          {
            ...att,
            'phase': 'open',
            'mine': {'status': 'late', 'checked_in_at': 5000, 'gps_flag': 'out_of_range'},
          },
        ],
        'activities': [
          {
            'activity_id': 'q1',
            'run_no': 2,
            'phase': 'open',
            'title': 'Q',
            'items': [
              {'id': 'i1', 'type': 'single', 'prompt': 'p', 'options': <Object>[]},
            ],
            'mine': [
              {'item_id': 'i1', 'rev': 1},
            ],
          },
        ],
      }),
    );
    expect(s.synced, isTrue);
    final a = s.attendance['a1']!;
    expect([a.mode, a.closesAt, a.codeRequired, a.mine!.status, a.mine!.gpsFlag], ['gps', 9000, true, 'late', 'out_of_range']);
    expect(s.activities['q1']!.mine, {'i1': 1});
    expect(s.activities['q1']!.runNo, 2);
  });

  test('students\' lists follow activityRevision (activities only) and resyncRevision (a snapshot after the first)', () {
    var s = reduceLive(const LiveState(), ev('snapshot'));
    expect(s.resyncRevision, 0);
    s = reduceLive(s, ev('attendance.opened', att));
    s = reduceLive(s, ev('attendance.settled', {'attendance_id': 'a1', 'record_count': 30}));
    expect([s.settledRevision, s.activityRevision], [2, 0]);
    s = reduceLive(s, ev('activity.opened', {'activity_id': 'q1', 'run_no': 1, 'title': 'Q', 'items': <Object>[]}));
    s = reduceLive(s, ev('activity.settled', {'activity_id': 'q1'}));
    expect([s.settledRevision, s.activityRevision], [4, 2]);
    s = reduceLive(s, ev('snapshot'));
    expect(s.resyncRevision, 1);
  });

  test('attendance lifecycle: opened → updated (counts + change) → closed → settled', () {
    var s = reduceLive(const LiveState(), ev('attendance.opened', att));
    expect(s.openAttendance!.isOpen, isTrue);
    expect(s.settledRevision, 1);
    s = reduceLive(
      s,
      ev('attendance.updated', {
        'attendance_id': 'a1',
        'counts': {'on_time': 3, 'late': 1, 'absent': 26, 'leave': 0, 'out_of_range': 1, 'roster': 30},
        'changed': {'user_id': 'u9', 'status': 'late', 'gps_flag': 'out_of_range'},
      }),
    );
    expect(s.attendance['a1']!.counts!['on_time'], 3);
    expect([s.lastChange!.userId, s.lastChange!.status, s.lastChange!.serial], ['u9', 'late', 1]);
    s = reduceLive(s, ev('attendance.closed', {'attendance_id': 'a1', 'closed_at': 1}));
    expect(s.attendance['a1']!.phase, 'closing');
    s = reduceLive(s, ev('attendance.settled', {'attendance_id': 'a1', 'record_count': 30}));
    expect(s.attendance, isEmpty);
    expect(s.settledRevision, 2);
  });

  test('activity: opened, extended, revealed with items, stats, my answer, reset, settled', () {
    var s = reduceLive(
      const LiveState(),
      ev('activity.opened', {'activity_id': 'q1', 'run_no': 1, 'title': 'Q', 'ends_at': 50, 'items': <Object>[]}, 10),
    );
    expect(s.activities['q1']!.openedAt, 10);
    s = reduceLive(
      s,
      ev('activity.updated', {
        'activity_id': 'q1',
        'ends_at': 90,
        'revealed': true,
        'items': [
          {'id': 'i1'},
        ],
      }),
    );
    expect([s.activities['q1']!.endsAt, s.activities['q1']!.revealed, s.activities['q1']!.items.length], [90, true, 1]);
    s = reduceLive(s, ev('stats.update', {'activity_id': 'q1', 'answered_count': 12, 'roster_count': 30}));
    expect(s.activities['q1']!.answeredCount, 12);
    s = reduceLive(s, ev('answer.accepted', {'activity_id': 'q1', 'item_id': 'i1', 'rev': 2}));
    expect(s.activities['q1']!.mine, {'i1': 2});
    s = reduceLive(s, ev('activity.reset', {'activity_id': 'q1', 'run_no': 2}));
    expect([s.activities['q1']!.runNo, s.activities['q1']!.mine, s.activities['q1']!.stats], [2, <String, int>{}, null]);
    s = reduceLive(s, ev('activity.settled', {'activity_id': 'q1'}));
    expect(s.activities, isEmpty);
  });

  test('after reveal, staff keep their own stats.update over the de-identified student copy', () {
    var s = reduceLive(const LiveState(), ev('activity.opened', {'activity_id': 'q1', 'run_no': 1, 'items': <Object>[]}));
    final staff = {
      'activity_id': 'q1',
      'run_no': 1,
      'answered_count': 2,
      'items': [
        {
          'item_id': 'i1',
          'answered_user_ids': ['s1', 's2'],
        },
      ],
    };
    s = reduceLive(s, ev('stats.update', staff));
    s = reduceLive(
      s,
      ev('stats.update', {'activity_id': 'q1', 'run_no': 1, 'answered_count': 2, 'items': <Object>[], 'audience': 'students'}),
    );
    expect(s.activities['q1']!.stats, staff);
    // A student only ever gets the student copy.
    var st = reduceLive(const LiveState(), ev('activity.opened', {'activity_id': 'q1', 'run_no': 1, 'items': <Object>[]}));
    st = reduceLive(st, ev('stats.update', {'activity_id': 'q1', 'run_no': 1, 'answered_count': 3, 'audience': 'students'}));
    expect(st.activities['q1']!.answeredCount, 3);
  });

  test('events for unknown units and unknown types leave the state alone', () {
    const s = LiveState();
    expect(identical(reduceLive(s, ev('attendance.closed', {'attendance_id': 'nope'})), s), isTrue);
    expect(identical(reduceLive(s, ev('peer.targets')), s), isTrue);
    expect(reduceLive(s, ev('roster.changed')).rosterRevision, 1);
  });
}
