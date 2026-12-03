import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';

LiveEnvelope ev(String type, [Map<String, dynamic> data = const {}]) => LiveEnvelope(type: type, seq: 1, ts: 0, data: data);

const counts = {'ok': 2, 'lost': 1, 'fast': 1, 'slow': 0};

void main() {
  test('staff snapshot: shares and trend; student snapshot: own choice', () {
    final staff = reduceLive(
      const LiveState(),
      ev('snapshot', {
        'feedback': {
          'open': true,
          'opened_at': 60000,
          'round': 3,
          'counts': counts,
          'responders': 4,
          'trend': [
            {'at': 60000, 'counts': counts},
          ],
        },
      }),
    ).feedback;
    expect(staff.open, isTrue);
    expect(staff.share('ok'), 50);
    expect(staff.share('slow'), 0);
    expect(staff.trend.single.counts['lost'], 1);

    final student = reduceLive(
      const LiveState(),
      ev('snapshot', {
        'feedback': {
          'open': true,
          'opened_at': 1,
          'round': 3,
          'mine': {'choice': 'lost', 'expires_at': 1000},
        },
      }),
    ).feedback;
    expect(student.mineAt(999), 'lost');
    expect(student.mineAt(1000), isNull);
    // No feedback in the snapshot (an older server): off.
    expect(reduceLive(const LiveState(), ev('snapshot')).feedback.open, isFalse);
  });

  test('update merges the minute point; a new round clears choices and shares; close clears the trend', () {
    var s = reduceLive(const LiveState(), ev('feedback.state', {'open': true, 'opened_at': 0, 'round': 1}));
    s = reduceLive(
      s,
      ev('feedback.mine', {
        'round': 1,
        'mine': {'choice': 'fast', 'expires_at': 9},
      }),
    );
    expect(s.feedback.mine, 'fast');
    s = reduceLive(
      s,
      ev('feedback.mine', {
        'round': 0,
        'mine': {'choice': 'ok', 'expires_at': 9},
      }),
    );
    expect(s.feedback.mine, 'fast', reason: 'a stale round is ignored');

    for (final n in [1, 2]) {
      s = reduceLive(
        s,
        ev('feedback.update', {
          'round': 1,
          'counts': {'ok': n},
          'responders': n,
          'point': {
            'at': 60000,
            'counts': {'ok': n},
          },
        }),
      );
    }
    expect(s.feedback.trend, hasLength(1));
    expect(s.feedback.responders, 2);

    s = reduceLive(s, ev('feedback.state', {'open': true, 'opened_at': 0, 'round': 2}));
    expect(s.feedback.mine, isNull);
    expect(s.feedback.responders, 0);
    expect(s.feedback.trend, hasLength(1), reason: 'a reset keeps the trend');

    s = reduceLive(s, ev('feedback.state', {'open': false, 'round': 2}));
    expect(s.feedback.open, isFalse);
    expect(s.feedback.trend, isEmpty);
  });
}
