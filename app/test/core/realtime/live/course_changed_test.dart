import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/course_changed.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';

LiveEnvelope env(String type, Map<String, dynamic> data) => LiveEnvelope(type: type, seq: 0, ts: 0, data: data);

void main() {
  group('course.changed reducer', () {
    test('counts hints per scope and remembers the last id and rev', () {
      var s = const LiveState();
      s = reduceLive(s, env('course.changed', {'course_id': 'c1', 'scope': 'assignments', 'id': 'h1', 'rev': 3}));
      s = reduceLive(s, env('course.changed', {'course_id': 'c1', 'scope': 'assignments'}));
      s = reduceLive(s, env('course.changed', {'course_id': 'c1', 'scope': 'roster'}));
      expect(s.changedRevision, {'assignments': 2, 'roster': 1});
      expect(s.changedId['assignments'], ''); // the last one named no row
      expect(s.changedRev['assignments'], 0);
      s = reduceLive(s, env('course.changed', {'course_id': 'c1', 'scope': 'assignments', 'id': 'h2', 'rev': 9}));
      expect(s.changedId['assignments'], 'h2');
      expect(s.changedRev['assignments'], 9);
      expect(s.changedRevision['assignments'], 3);
    });

    test('an unknown scope, a missing scope and other types change nothing (same state object)', () {
      const s = LiveState();
      expect(identical(reduceLive(s, env('course.changed', {'scope': 'from_the_future'})), s), isTrue);
      expect(identical(reduceLive(s, env('course.changed', {})), s), isTrue);
      expect(identical(reduceLive(s, env('course.changed', {'scope': 5})), s), isTrue);
      expect(identical(reduceLive(s, env('something.new', {'scope': 'assignments'})), s), isTrue);
    });

    test('every scope the server may send is known', () {
      expect(courseChangedScopes, containsAll(['assignments', 'submissions', 'roster', 'groups', 'grades', 'exams', 'attendance']));
    });

    test('it is not a content event (no id or op): the content stream ignores it', () {
      expect(ContentEvent.parse(env('course.changed', {'scope': 'assignments'})), isNull);
    });
  });

  test('submission.changed parses its rows', () {
    final e = ContentEvent.parse(
      env('submission.changed', {
        'course_id': 'c1',
        'id': 'h1',
        'op': 'submit',
        'rows': [
          {'user_id': 'u1', 'version': 2},
        ],
      }),
    );
    expect(e?.rows?.single['user_id'], 'u1');
  });

  group('spreadChanged', () {
    test('a second call with the same key while one waits is dropped; another key is not', () async {
      final saved = liveChangedDelay;
      liveChangedDelay = () => const Duration(milliseconds: 20);
      addTearDown(() => liveChangedDelay = saved);
      var a = 0;
      var b = 0;
      spreadChanged('k1', () => a++);
      spreadChanged('k1', () => a++);
      spreadChanged('k2', () => b++);
      expect([a, b], [0, 0]);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect([a, b], [1, 1]);
      spreadChanged('k1', () => a++); // free again once it ran
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(a, 2);
    });

    test('zero wait reads at once', () {
      var n = 0;
      spreadChanged('now', () => n++);
      expect(n, 1);
    });
  });
}
