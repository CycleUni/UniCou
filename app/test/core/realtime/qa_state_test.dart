import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';

LiveEnvelope ev(String type, [Map<String, dynamic> data = const {}]) => LiveEnvelope(type: type, seq: 1, ts: 0, data: data);

Map<String, dynamic> q(String id, {int votes = 0, int at = 0, bool pinned = false, bool mine = false, bool voted = false}) => {
  'id': id,
  'text': 'Q $id',
  'created_at': at,
  'votes': votes,
  'answered': false,
  'pinned': pinned,
  'mine': mine,
  'voted': voted,
};

void main() {
  test('snapshot, sorting: pinned first, then votes (top) or time (newest)', () {
    final s = reduceLive(
      const LiveState(),
      ev('snapshot', {
        'qa': {
          'open': true,
          'opened_at': 1,
          'questions': [q('a', votes: 5, at: 1), q('b', votes: 1, at: 2), q('c', at: 3, pinned: true)],
        },
      }),
    );
    expect(s.qa.open, isTrue);
    expect(s.qa.sorted(QaSort.top).map((x) => x.id), ['c', 'a', 'b']);
    expect(s.qa.sorted(QaSort.newest).map((x) => x.id), ['c', 'b', 'a']);
  });

  test('pushes: a question keeps the viewer\'s own flags; votes, voted, mine, removed, state and cleared', () {
    var s = reduceLive(
      const LiveState(),
      ev('snapshot', {
        'qa': {
          'open': true,
          'questions': [q('a', mine: true), q('b', voted: true, votes: 1)],
        },
      }),
    );
    // A broadcast copy carries no own flags: they stay.
    s = reduceLive(s, ev('qa.question', {...q('b', votes: 1), 'answered': true}..remove('voted')));
    expect(s.qa.questions['b']!.voted, isTrue);
    expect(s.qa.questions['b']!.answered, isTrue);

    s = reduceLive(s, ev('qa.question', q('n', at: 9)));
    s = reduceLive(s, ev('qa.mine', {'id': 'n', 'mine': true}));
    expect(s.qa.questions['n']!.mine, isTrue);

    s = reduceLive(
      s,
      ev('qa.votes', {
        'votes': [
          {'id': 'a', 'votes': 4},
          {'id': 'gone', 'votes': 1},
        ],
      }),
    );
    expect(s.qa.questions['a']!.votes, 4);

    s = reduceLive(s, ev('qa.voted', {'id': 'b', 'voted': false}));
    expect(s.qa.questions['b']!.voted, isFalse);

    s = reduceLive(s, ev('qa.removed', {'id': 'n'}));
    expect(s.qa.questions.keys, ['a', 'b']);

    s = reduceLive(s, ev('qa.state', {'open': false, 'opened_at': null, 'cleared': false}));
    expect(s.qa.open, isFalse);
    expect(s.qa.questions, hasLength(2));
    s = reduceLive(s, ev('qa.state', {'open': false, 'opened_at': null, 'cleared': true}));
    expect(s.qa.questions, isEmpty);
  });
}
