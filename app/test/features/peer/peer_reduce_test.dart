import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/peer/peer_models.dart';

import 'peer_fixtures.dart';

LiveState fold(LiveState s, String type, Map<String, Object?> data) =>
    reduceLive(s, LiveEnvelope(type: type, seq: 1, ts: 0, data: Map<String, dynamic>.of(data)));

void main() {
  test('snapshot, peer.targets and peer.reviewed fold into the activity peer state', () {
    var s = fold(const LiveState(), 'snapshot', {
      'activities': [
        livePeerJson(student: true, reviewed: ['g:g3']),
      ],
    });
    var p = LivePeer.fromJson(s.activities['p1']!.peer!);
    expect(p.mode, 'inter');
    expect(p.criteria.first.describe(4), '良好');
    expect(p.myGroup!.members.map((m) => m.userId), ['s1', 's2', 's3']);
    expect(p.targets, isEmpty);

    s = fold(s, 'peer.targets', {
      'activity_id': 'p1',
      'group_ids': ['g2'],
      'targets': [peerTarget('g2', '第二組')],
    });
    p = LivePeer.fromJson(s.activities['p1']!.peer!);
    expect(p.targets.single.groupName, '第二組');
    expect(p.reviewed, {'g:g3'});

    s = fold(s, 'peer.reviewed', {'activity_id': 'p1', 'target_key': 'g:g2', 'rev': 1});
    s = fold(s, 'peer.reviewed', {'activity_id': 'p1', 'target_key': 'g:g2', 'rev': 2});
    expect(LivePeer.fromJson(s.activities['p1']!.peer!).reviewed, {'g:g3', 'g:g2'});
    // Unknown activity: unchanged.
    expect(identical(fold(s, 'peer.targets', {'activity_id': 'zz', 'targets': <Object>[]}), s), isTrue);
  });

  test('results parse ranks, totals and the groups of the run; scores format compactly', () {
    final r = PeerResults.fromJson(peerResultsJson());
    expect([for (final t in r.targets) t.rank], [1, 2, null]);
    expect(r.groups.map((g) => g.groupName), ['第二組', '第一組', '第三組']);
    expect(r.targets.first.criterion('c1')!.distribution, [0, 0, 0, 2, 2]);
    expect(formatPeerScore(12.5), '12.5');
    expect(formatPeerScore(8), '8');
    expect(formatPeerScore(7.25), '7.25');
    expect(formatPeerScore(null), '–');
  });
}
