import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/demo/demo_backend.dart';

void main() {
  const cid = DemoBackend.courseId;

  test('writes outside the scripted scenes are refused, reads fall back to recorded data', () async {
    final b = DemoBackend();
    final (status, body) = await b.handle('POST', '/courses/$cid/announcements', '', {'title': 'x'});
    expect(status, 403);
    expect(((body as Map)['error'] as Map)['code'], 'demo.readOnly');

    final (s2, course) = await b.handle('GET', '/courses/$cid', '', null);
    expect(s2, 200);
    expect((course as Map)['id'], cid);

    final (s3, unknown) = await b.handle('GET', '/courses/$cid/nothing-recorded-here', '', null);
    expect(s3, 200);
    expect(unknown, {'results': <Object>[], 'next_cursor': null});
  });

  test('opening attendance pushes check-ins over the live channel until closed', () {
    fakeAsync((async) {
      final b = DemoBackend();
      final frames = <Map<String, dynamic>>[];
      final c = b.connect(Uri.parse('wss://demo.invalid/live'), const []);
      c.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));
      c.send(jsonEncode({'type': 'hello'}));
      async.flushMicrotasks();
      expect(frames.single['type'], 'snapshot');

      late Map<String, dynamic> sheet;
      b.handle('POST', '/courses/$cid/attendance', '', {'mode': 'code'}).then((r) => sheet = r.$2! as Map<String, dynamic>);
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 20));
      expect(frames.where((f) => f['type'] == 'attendance.updated'), isNotEmpty);

      late Map<String, dynamic> records;
      b.handle('GET', '/attendance/${sheet['id']}/records', '', null).then((r) => records = r.$2! as Map<String, dynamic>);
      async.flushMicrotasks();
      final present = (records['results'] as List).cast<Map<String, dynamic>>().where((r) => r['status'] == 'on_time');
      expect(present, isNotEmpty);

      b.handle('POST', '/attendance/${sheet['id']}/close', '', null);
      async.elapse(const Duration(seconds: 5));
      expect(frames.map((f) => f['type']), containsAll(['attendance.closed', 'attendance.settled']));
      final after = frames.length;
      async.elapse(const Duration(seconds: 30));
      expect(frames.length, after, reason: 'no check-ins after the sheet closes');
      c.close();
    });
  });

  test('a live question collects answers and stops at the close', () {
    fakeAsync((async) {
      final b = DemoBackend();
      final frames = <Map<String, dynamic>>[];
      final c = b.connect(Uri.parse('wss://demo.invalid/live'), const []);
      c.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));

      b.handle('POST', '/activities/${DemoBackend.questionId}/open', '', {'duration_sec': 120});
      async.elapse(const Duration(seconds: 30));
      final stats = frames.where((f) => f['type'] == 'stats.update').toList();
      expect(stats, isNotEmpty);

      b.handle('POST', '/activities/${DemoBackend.questionId}/close', '', null);
      async.elapse(const Duration(seconds: 3));
      expect(frames.map((f) => f['type']), containsAll(['activity.opened', 'activity.closed', 'activity.settled']));
      final after = frames.length;
      async.elapse(const Duration(seconds: 30));
      expect(frames.length, after);
      c.close();
    });
  });
}
