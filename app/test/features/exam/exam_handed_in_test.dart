import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/exam/exam_list.dart';

void main() {
  LiveActivity exam({bool? handedIn}) => LiveActivity.fromJson({
    'activity_id': 'e1',
    'run_no': 1,
    'kind': 'exam',
    'phase': 'open',
    'review': 'score',
    'mine': <Object>[],
    'handed_in': ?handedIn,
  });

  test('an exam that shows no question is known to be handed in by what the server says', () {
    expect(examHandedIn(exam(handedIn: true)), isTrue);
    expect(examHandedIn(exam(handedIn: false)), isFalse);
    expect(examHandedIn(exam()), isFalse, reason: 'an older server does not say');
  });

  test('a paper the server collected counts too, and an update that says nothing of it changes nothing', () {
    final before = LiveState(activities: {'e1': exam(handedIn: false)});
    LiveState after(LiveState s, Map<String, dynamic> d) =>
        reduceLive(s, LiveEnvelope(type: 'activity.updated', seq: 1, ts: 0, data: {'activity_id': 'e1', ...d}));
    final collected = after(before, {'phase': 'closed', 'ended_reason': 'time_up', 'handed_in': true});
    expect(examHandedIn(collected.activities['e1']!), isTrue);
    expect(examHandedIn(after(collected, {'ends_at': 5}).activities['e1']!), isTrue);
  });
}
