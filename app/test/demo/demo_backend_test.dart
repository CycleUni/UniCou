import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/token_stores.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/demo/demo_world.dart';
import 'package:unicou_app/shared/uploads/upload_policy.dart';
import 'package:unicou_app/shared/uploads/upload_repository.dart';

void main() {
  const cid = DemoBackend.courseId;
  final live = Uri.parse('wss://demo.invalid/api/v1/courses/$cid/live/ws');

  Future<(int, dynamic)> ask(DemoBackend b, String method, String path, [String query = '', Object? data]) =>
      b.handle(method, path, query, data);
  String? codeOf(dynamic body) => ((body as Map)['error'] as Map?)?['code'] as String?;

  test('an action the demo cannot do is refused, and a read nobody planned for says so and is noted', () async {
    final b = DemoBackend();
    final (status, body) = await ask(b, 'DELETE', '/me');
    expect((status, codeOf(body)), (403, 'client.errDemoReadOnly'));
    expect(b.unhandled, isEmpty);

    final (s2, unknown) = await ask(b, 'GET', '/courses/$cid/nothing-here');
    expect((s2, codeOf(unknown)), (404, 'client.errDemoNoData'));
    expect(b.unhandled, ['GET /courses/$cid/nothing-here']);
  });

  test('the course list has one course of every kind, on the calendar of today', () async {
    final b = DemoBackend(clock: () => DateTime.utc(2027, 3, 10));
    final (_, open) = await ask(b, 'GET', '/courses', 'archived=false');
    final rows = ((open as Map)['results'] as List).cast<Map<String, dynamic>>();
    expect(rows.map((c) => c['date_mode']).toSet(), {'term', 'range', 'open'});
    expect(rows.map((c) => c['semester']).toSet(), {'115-2', '116-1', null});
    expect(rows.any((c) => c['school_managed'] == true), isTrue);
    final (_, archived) = await ask(b, 'GET', '/courses', 'archived=true');
    expect(((archived as Map)['results'] as List).single, containsPair('semester', '114-2'));
    final (_, config) = await ask(b, 'GET', '/config');
    expect((((config as Map)['terms'] as List).single as Map)['current'], containsPair('code', '115-2'));
  });

  test('a set can be shared, and the friend\'s set previewed without answers and saved', () async {
    final b = DemoBackend();
    const path = '/me/question-sets/${DemoWorld.setId}';
    String? tokenOf(Object? set) => ((set as Map)['share'] as Map?)?['token'] as String?;
    expect(DemoWorld.sharedToken, hasLength(43));
    expect(tokenOf((await ask(b, 'GET', path)).$2), isNull);
    final first = ((await ask(b, 'POST', '$path/share', '', {'renew': false})).$2 as Map)['token'];
    expect(first, hasLength(43));
    expect(((await ask(b, 'POST', '$path/share', '', {'renew': false})).$2 as Map)['token'], first);
    expect(tokenOf((await ask(b, 'GET', path)).$2), first);
    expect((await ask(b, 'POST', '/shared-question-sets/open', '', {'token': first})).$2, {'mine': true, 'id': DemoWorld.setId});
    await ask(b, 'POST', '$path/share', '', {'renew': true});
    expect((await ask(b, 'POST', '/shared-question-sets/open', '', {'token': first})).$1, 404);
    expect((await ask(b, 'DELETE', '$path/share')).$1, 204);
    expect(tokenOf((await ask(b, 'GET', path)).$2), isNull);

    final (_, shared) = await ask(b, 'POST', '/shared-question-sets/open', '', {'token': DemoWorld.sharedToken});
    expect('$shared', isNot(contains('is_correct')));
    final (saved, copy) = await ask(b, 'POST', '/shared-question-sets/save', '', {'token': DemoWorld.sharedToken});
    expect(saved, 201);
    final (_, mine) = await ask(b, 'GET', '/me/question-sets/${(copy as Map)['id']}');
    expect((mine as Map)['items'], hasLength(copy['item_count'] as int));
    expect('$mine', contains('is_correct'));
  });

  test('question sets are kept in memory: create, edit with rev, progress, add to a course, delete', () async {
    final b = DemoBackend();
    final (made, set) = await ask(b, 'POST', '/me/question-sets', '', {'title': 'Mine'});
    expect(made, 201);
    final path = '/me/question-sets/${(set as Map)['id']}';
    final items = [
      {
        'type': 'single',
        'prompt': 'Q',
        'options': [
          {'label': 'a', 'is_correct': true},
          {'label': 'b', 'is_correct': false},
        ],
      },
    ];
    final (saved, after) = await ask(b, 'PATCH', path, '', {'rev': set['rev'], 'items': items});
    expect(saved, 200);
    final item = ((after as Map)['items'] as List).single as Map;
    expect(item['id'], isNotEmpty);
    expect((await ask(b, 'PATCH', path, '', {'rev': set['rev'], 'title': 'late'})).$1, 409);

    final progress = {
      item['id']: {'last_correct': true, 'wrong_count': 0, 'at': 1},
    };
    await ask(b, 'PUT', '$path/progress', '', {'items': progress});
    expect(((await ask(b, 'GET', path)).$2 as Map)['progress'], progress);

    final (_, added) = await ask(b, 'POST', '$path/add-to-course', '', {
      'course_id': cid,
      'item_ids': [item['id']],
      'status': 'ready',
    });
    expect((added as Map)['created'], 1);
    final (_, bank) = await ask(b, 'GET', '/courses/$cid/activities', 'status=ready');
    expect([for (final a in (bank as Map)['results'] as List) (a as Map)['title']], contains('Q'));

    expect((await ask(b, 'DELETE', path)).$1, 204);
    expect((await ask(b, 'GET', path)).$1, 404);
  });

  test('English answers have no Chinese in them', () async {
    final b = DemoBackend(english: true);
    final reads = [
      for (final r in b.world.routes.keys)
        if (r.startsWith('GET ')) r.substring(4),
    ];
    const ids = [DemoBackend.examId, DemoBackend.questionId, DemoWorld.quizId, DemoWorld.peerId];
    final student = '${b.world.roster[1]['user_id']}';
    for (final path in reads) {
      for (final id in path.startsWith('/activities/') ? ids : ['x']) {
        final p = path
            .replaceFirst(':cid', cid)
            .replaceFirst('/activities/:id', '/activities/$id')
            .replaceFirst('/question-sets/:id', '/question-sets/${DemoWorld.setId}')
            .replaceAll(':uid', student);
        final (_, body) = await ask(b, 'GET', p);
        final text = body is List<int> ? utf8.decode(body) : jsonEncode(body);
        final at = text.indexOf(RegExp('[\u4e00-\u9fff]'));
        expect(at, -1, reason: '$p: ${at < 0 ? '' : text.substring(max(0, at - 40), min(text.length, at + 40))}');
      }
    }
    for (final q in ['item=01a28bef-33bc-7099-9c65-c5adf0b14468', 'user=$student']) {
      expect(
        jsonEncode((await ask(b, 'GET', '/activities/${DemoBackend.examId}/responses', q)).$2),
        isNot(contains(RegExp('[\u4e00-\u9fff]'))),
        reason: q,
      );
    }
  });

  test('files are bytes, and a template comes from the demo\'s own folder', () async {
    final asked = <String>[];
    final api = Dio(BaseOptions(baseUrl: 'https://demo.invalid/api/v1'))
      ..httpClientAdapter = DemoAdapter(
        DemoBackend(),
        staticFile: (p) async {
          asked.add(p);
          return [1, 2];
        },
      );
    final bytes = Options(responseType: ResponseType.bytes);
    final csv = await api.get<List<int>>('/courses/$cid/attendance/export', options: bytes);
    expect(utf8.decode(csv.data!), contains('11314001'));
    final template = await api.get<List<int>>('https://demo.invalid/templates/question-import-template.csv', options: bytes);
    expect(template.data, [1, 2]);
    expect(asked, ['templates/question-import-template.csv']);
  });

  test('an uploaded file is kept in the page and comes back as it was', () async {
    final store = MemoryTokenStore();
    final files = UploadRepository(
      ApiClient(baseUrl: 'https://demo.invalid/api/v1', store: store, adapter: DemoAdapter(DemoBackend()), onSessionEnded: () {}),
    );
    final bytes = List.generate(70000, (i) => i % 251);
    final ticket = await files.ticket(
      purpose: UploadPurpose.assignmentSubmission,
      courseId: cid,
      contentType: 'application/pdf',
      size: bytes.length,
      name: 'mine.pdf',
    );
    await files.put(
      ticket,
      body: Stream.fromIterable([bytes.sublist(0, 40000), bytes.sublist(40000)]),
      size: bytes.length,
      contentType: 'application/pdf',
    );
    expect(await files.download(ticket.fileId), bytes);
  });

  test('the student is asked to check in, answers the question, and sees the result', () {
    fakeAsync((async) {
      final b = DemoBackend(student: true);
      final frames = <Map<String, dynamic>>[];
      final c = b.connect(live, const []);
      c.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));
      c.send(jsonEncode({'type': 'hello'}));
      async.elapse(const Duration(seconds: 6));
      expect(frames.map((f) => f['type']), contains('activity.opened'));
      dynamic answer;
      b
          .handle('POST', '/activities/${DemoBackend.questionId}/responses', '', {
            'answer': {
              'options': <String>['x'],
            },
          })
          .then((r) => answer = r.$2);
      async.elapse(const Duration(seconds: 20));
      expect((answer as Map)['rev'], 1);
      expect(frames.map((f) => f['type']), contains('activity.closed'));
      c.close();
    });
  });

  test('opening attendance pushes check-ins over the live channel until closed', () {
    fakeAsync((async) {
      final b = DemoBackend();
      final frames = <Map<String, dynamic>>[];
      final c = b.connect(live, const []);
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
      final c = b.connect(live, const []);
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

  test('own classes: one at a time, an edit or deletion can be put back, and two cannot meet at once', () async {
    final b = DemoBackend();
    Future<List<Map<String, dynamic>>> entries() async =>
        (((await ask(b, 'GET', '/me/timetable')).$2 as Map)['entries'] as List).cast<Map<String, dynamic>>();
    Future<List<Map<String, dynamic>>> versions() async =>
        (((await ask(b, 'GET', '/me/timetable/history')).$2 as Map)['versions'] as List).cast<Map<String, dynamic>>();
    const yoga = {'title': 'Yoga', 'weekday': 6, 'period_from': 1, 'period_to': 2, 'location': null, 'teacher': null};
    final kept = (await versions()).length;
    final (made, entry) = await ask(b, 'POST', '/me/timetable/entries', '', yoga);
    final id = (entry as Map)['id'] as String;
    expect(made, 201);
    expect((await ask(b, 'POST', '/me/timetable/entries', '', yoga)).$1, 400);
    expect((await ask(b, 'PUT', '/me/timetable/entries/$id', '', {...yoga, 'title': 'Pilates'})).$1, 200);
    expect((await ask(b, 'DELETE', '/me/timetable/entries/$id')).$1, 204);
    expect((await ask(b, 'DELETE', '/me/timetable/entries/$id')).$1, 404);
    expect([for (final v in (await versions()).take(2)) (v['title'], v['action'])], [('Pilates', 'delete'), ('Yoga', 'edit')]);
    expect(await versions(), hasLength(kept + 2));
    expect((await ask(b, 'POST', '/me/timetable/history/${(await versions()).first['id']}/restore')).$1, 200);
    expect((await entries()).singleWhere((e) => e['id'] == id)['title'], 'Pilates');
    expect(await versions(), hasLength(kept + 1));
    expect(((await ask(b, 'GET', '/me/timetable')).$2 as Map)['has_history'], isTrue);
  });

  test('every change of the AI tool can really be taken back, once, and its notice stays closed', () async {
    final b = DemoBackend();
    Future<List<Map<String, dynamic>>> changes(String q) async =>
        (((await ask(b, 'GET', '/ai-changes', q)).$2 as Map)['results'] as List).cast<Map<String, dynamic>>();
    final own = await changes(''), course = await changes('course_id=$cid');
    expect((own.length, course.length), (2, 2));
    expect(await changes('course_id=other'), isEmpty);
    for (final c in [...own, ...course]) {
      expect((await ask(b, 'POST', '/ai-changes/${c['id']}/undo')).$1, 204, reason: '${c['id']}');
      final (again, body) = await ask(b, 'POST', '/ai-changes/${c['id']}/undo');
      expect((again, codeOf(body)), (409, 'aiChanges.errAlreadyUndone'));
    }
    final entries = ((await ask(b, 'GET', '/me/timetable')).$2 as Map)['entries'] as List;
    expect([for (final e in entries) (e as Map)['period_from']], containsAll([5, 2]));
    final notice = course.firstWhere((c) => c['target'] == 'announcement');
    expect(((await ask(b, 'GET', '/announcements/${notice['target_id']}')).$2 as Map)['title'], '課程公告');
    expect((await ask(b, 'GET', '/activities/${course.firstWhere((c) => c['target'] == 'activity')['target_id']}')).$1, 404);

    await ask(b, 'PUT', '/ai-changes/dismissals', '', {'course_id': null, 'target': 'timetable', 'until': own.first['created_at']});
    expect((await changes('')).every((c) => c['dismissed'] == true), isTrue);
    expect((await changes('course_id=$cid')).any((c) => c['dismissed'] == true), isFalse);
    // A student's tool changed nothing in the course.
    expect((await ask(DemoBackend(student: true), 'GET', '/ai-changes', 'course_id=$cid')).$2, {'results': <Object>[]});
  });
}
