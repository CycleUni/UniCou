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

  test('students\' lists patch from lastActivityChange (activities only); resyncRevision bumps on a later snapshot', () {
    var s = reduceLive(const LiveState(), ev('snapshot'));
    expect(s.resyncRevision, 0);
    s = reduceLive(s, ev('attendance.opened', att));
    s = reduceLive(s, ev('attendance.settled', {'attendance_id': 'a1', 'record_count': 30}));
    expect(s.settledRevision, 2);
    expect(s.lastActivityChange, isNull);
    final q1 = {'activity_id': 'q1', 'kind': 'question', 'run_no': 1, 'title': 'Q', 'items': <Object>[]};
    s = reduceLive(s, ev('activity.opened', q1));
    final opened = s.lastActivityChange!;
    expect([opened.activityId, opened.opened, opened.title, opened.kind], ['q1', true, 'Q', 'question']);
    s = reduceLive(s, ev('activity.settled', {'activity_id': 'q1'}));
    final settled = s.lastActivityChange!;
    expect([settled.activityId, settled.opened, settled.title, settled.serial > opened.serial], ['q1', false, 'Q', true]);
    expect(s.settledRevision, 4);
    s = reduceLive(s, ev('snapshot'));
    expect(s.resyncRevision, 1);
  });

  test('a settlement keeps the closed copy with its key, counts and my marks; reopening drops it', () {
    final item = {
      'id': 'i1',
      'type': 'single',
      'prompt': 'p',
      'options': [
        {'id': 'o1', 'label': 'A'},
      ],
    };
    final open = {
      'activity_id': 'q1',
      'kind': 'question',
      'run_no': 1,
      'title': 'Q',
      'items': [item],
    };
    var s = reduceLive(const LiveState(), ev('activity.opened', open));
    s = reduceLive(
      s,
      ev('activity.settled', {
        'activity_id': 'q1',
        'revealed': true,
        'items': [
          {
            ...item,
            'options': [
              {'id': 'o1', 'label': 'A', 'is_correct': true},
            ],
          },
        ],
        'stats': {'activity_id': 'q1', 'answered_count': 1, 'roster_count': 3},
        'my_correct': {'i1': true},
      }),
    );
    expect(s.activities, isEmpty);
    final done = s.settled['q1']!;
    expect([done.phase, done.revealed, done.stats!['answered_count']], ['closed', true, 1]);
    expect(done.myCorrect, {'i1': true});
    expect(((done.items.first['options'] as List).first as Map)['is_correct'], isTrue);
    s = reduceLive(s, ev('activity.opened', {...open, 'run_no': 2}));
    expect(s.settled, isEmpty);
  });

  test('a mark rides on activity.updated once the key shows', () {
    final q1 = {'activity_id': 'q1', 'run_no': 1, 'title': 'Q', 'items': <Object>[]};
    var s = reduceLive(const LiveState(), ev('activity.opened', q1));
    final marks = {'i1': false};
    s = reduceLive(s, ev('activity.updated', {'activity_id': 'q1', 'revealed': true, 'items': <Object>[], 'my_correct': marks}));
    expect(s.activities['q1']!.myCorrect, {'i1': false});
  });

  group('changed records of a live sheet', () {
    LiveEnvelope changed(String uid, String status, {int? rev, String sheet = 'a1'}) => ev('attendance.updated', {
      'attendance_id': sheet,
      'changed': {
        'user_id': uid,
        'status': status,
        'gps_flag': 'none',
        if (rev != null) ...{'rev': rev, 'checked_in_at': 7, 'leave_type': null},
      },
    });
    LiveState after(List<LiveEnvelope> events) => events.fold(const LiveState(), reduceLive);
    final open = ev('attendance.opened', att);

    test('the latest of every student is kept, the higher rev winning in any order', () {
      final s = after([open, changed('u1', 'on_time', rev: 1), changed('u2', 'late', rev: 3), changed('u2', 'on_time', rev: 2)]);
      final kept = s.attendanceChanges['a1']!;
      expect({for (final e in kept.entries) e.key: (e.value.status, e.value.rev)}, {'u1': ('on_time', 1), 'u2': ('late', 3)});
      expect(kept['u1']!.fields, {'status': 'on_time', 'gps_flag': 'none', 'rev': 1, 'checked_in_at': 7, 'leave_type': null});
      expect(s.lastChange!.status, 'on_time', reason: 'still the last one heard');
    });

    test('without a rev the last one heard counts, and says nothing of the fields it lacks', () {
      final s = after([open, changed('u1', 'on_time'), changed('u1', 'late')]);
      expect(s.attendanceChanges['a1']!['u1']!.fields, {'status': 'late', 'gps_flag': 'none'});
    });

    test('they go with their sheet: settled, or no longer in a snapshot', () {
      final two = [open, changed('u1', 'on_time', rev: 1), changed('u1', 'late', rev: 1, sheet: 'a2')];
      expect(
        after([
          ...two,
          ev('attendance.settled', {'attendance_id': 'a1'}),
        ]).attendanceChanges.keys,
        ['a2'],
      );
      final snap = ev('snapshot', {
        'attendance': [att],
        'activities': <Object>[],
      });
      expect(after([...two, snap]).attendanceChanges.keys, ['a1']);
    });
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
  });
}
