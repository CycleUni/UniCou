import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/demo/demo_exams.dart';
import 'package:unicou_app/features/courses/course_copy.dart';
import 'package:unicou_app/features/exam/exam_models.dart' show GradeEntry;
import 'package:unicou_app/features/exam/exam_monitor.dart' show MonitorView;
import 'package:unicou_app/features/exam/monitor_device.dart';
import 'package:unicou_app/features/seb/seb_repository.dart';
import 'package:unicou_app/l10n/gen/app_localizations_en.dart';

/// `signal_count` of each student in the monitor's answer.
Map<String, int> signalsOf(Map<String, dynamic> view) => {
  for (final s in (view['students'] as List).cast<Map<String, dynamic>>()) s['user_id'] as String: s['signal_count'] as int? ?? -1,
};

void main() {
  final base = Uri.parse('https://unicou.app/demo/');

  Future<(int, Object?)> ask(DemoBackend b, String method, String path, [String query = '', Object? data]) =>
      b.handle(method, path, query, data);
  Map<String, dynamic> mapOf(Object? body) => Map<String, dynamic>.from(body! as Map);
  String? codeOf(Object? body) => ((body as Map?)?['error'] as Map?)?['code'] as String?;

  test('each exam has its own address in the demo course', () {
    expect([for (final e in DemoExam.values) e.id], ['demo-exam-fullscreen', 'demo-exam-tat', 'demo-exam-seb']);
    expect(DemoExam.seb.path, '/courses/$demoCourseId/exam/demo-exam-seb');
    expect(DemoExam.byId('demo-exam-tat'), DemoExam.tat);
    expect(DemoExam.byId('tat'), isNull);
    expect((DemoExam.seb.param(english: false), DemoExam.seb.param(english: true)), ('seb', 'seb-en'));
  });

  test('the exam and language come from one parameter', () {
    expect(demoExamOf({'exam': 'tat-en'}), (exam: DemoExam.tat, english: true));
    expect(demoExamOf({'exam': 'seb'}), (exam: DemoExam.seb, english: false));
    for (final bad in ['', 'x', 'SEB', 'seb-fr', '-en', 'seb-en-en']) {
      expect(demoExamOf({'exam': bad}), isNull, reason: bad);
    }
    expect(demoExamOf({}), isNull);
  });

  test('starts on the exam unless the address already has a page', () {
    expect(demoStartPath(Uri.parse('$base?exam=tat')), DemoExam.tat.path);
    expect(demoStartPath(Uri.parse('$base?exam=tat#enforceLockdown')), DemoExam.tat.path);
    expect(demoStartPath(Uri.parse('$base?exam=tat#/home')), isNull);
    expect(demoStartPath(Uri.parse('$base?quit=seb')), '/seb/quit');
    expect(demoStartPath(Uri.parse('$base?quit=seb-en')), '/seb/quit');
    expect(demoStartPath(Uri.parse('$base?quit=seb#/home')), isNull);
    expect(demoStartPath(Uri.parse('$base?quit=x')), isNull);
    expect(demoStartPath(Uri.parse('$base?exam=nope')), isNull);
    expect(demoStartPath(base), isNull);
  });

  test('the quit address says the language', () {
    expect((demoSebQuit(english: false), demoSebQuit(english: true)), ('?quit=seb', '?quit=seb-en'));
  });

  test('links open the real programs', () {
    expect(demoSebFile(english: false), 'seb/exam-zh.seb');
    expect('${demoSebLink(base, english: false)}', 'sebs://unicou.app/demo/seb/exam-zh.seb');
    expect('${demoSebLink(Uri.parse('http://localhost:8787/demo/'), english: true)}', 'seb://localhost:8787/demo/seb/exam-en.seb');
    expect(demoTatLink(base, english: true), 'ms-edu-secureassessment:https://unicou.app/demo/?exam=tat-en#enforceLockdown');
  });

  test('links drop the query and fragment of the page they are made on', () {
    final page = Uri.parse('$base?exam=seb#/courses/$demoCourseId');
    expect('${demoSebLink(page, english: false)}', 'sebs://unicou.app/demo/seb/exam-zh.seb');
    expect(demoTatLink(page, english: false), 'ms-edu-secureassessment:https://unicou.app/demo/?exam=tat#enforceLockdown');
  });

  test('a student may start each exam; a teacher finds them ready', () async {
    final student = DemoBackend(student: true);
    final teacher = DemoBackend();
    for (final e in DemoExam.values) {
      final entry = mapOf((await ask(student, 'GET', '/activities/${e.id}/exam-entry')).$2);
      expect((entry['state'], entry['question_count']), ('ready', 3), reason: e.name);
      final limits = e == DemoExam.fullscreen;
      expect((entry['monitor'], entry['monitor_fullscreen']), (true, limits), reason: e.name);
      expect((entry['cover_on_blur'], entry['watermark']), (limits, limits), reason: e.name);
      for (final (b, status) in [(student, 'open'), (teacher, 'ready')]) {
        final a = mapOf((await ask(b, 'GET', '/activities/${e.id}')).$2);
        expect(a['status'], status, reason: e.name);
        final exam = a['exam'] as Map;
        expect((exam['monitor_fullscreen'], exam['cover_on_blur'], exam['watermark']), (limits, limits, limits), reason: e.name);
      }
      final items = mapOf((await ask(teacher, 'GET', '/activities/${e.id}')).$2)['items'] as List;
      expect([for (final i in items) (i as Map)['type']], ['single', 'multi', 'single']);
      expect([for (final i in items) (i as Map)['points']], [10, 10, 10]);
      for (final i in items) {
        expect(((i as Map)['options'] as List).where((o) => (o as Map)['is_correct'] == true), isNotEmpty);
      }
    }
  });

  test('the security page: the monitor\'s options, and students without limits added and taken off', () async {
    final b = DemoBackend();
    final aid = DemoExam.fullscreen.id;
    Future<SebSettings> settings() async => SebSettings.fromJson(mapOf((await ask(b, 'GET', '/activities/$aid/seb/settings')).$2));
    Future<bool> marked(String uid) async =>
        MonitorView.fromJson(mapOf((await ask(b, 'GET', '/activities/$aid/monitor')).$2)).students
            .singleWhere((s) => s.userId == uid)
            .noLimits;
    final before = await settings();
    expect((before.monitor.coverOnBlur, before.monitor.watermark, before.monitor.canUncover), (true, true, false));
    expect(before.noLimits, isEmpty);

    final members = mapOf((await ask(b, 'GET', '/courses/$demoCourseId/members', 'limit=100')).$2)['results'] as List;
    final student = members.cast<Map<Object?, Object?>>().firstWhere((m) => m['course_role'] == 'student');
    final uid = student['user_id']! as String;
    final put = await ask(b, 'PUT', '/activities/$aid/exam-students/$uid', '', {'no_limits': true});
    expect(put.$1, 200);
    expect(put.$2, {'no_limits': true});
    expect([for (final s in (await settings()).noLimits) (s.userId, s.displayName)], [(uid, student['display_name'])]);
    expect(await marked(uid), isTrue);
    await ask(b, 'PUT', '/activities/$aid/exam-students/$uid', '', {'no_limits': false});
    expect((await settings()).noLimits, isEmpty);
    expect(await marked(uid), isFalse);
    expect((await ask(b, 'PUT', '/activities/$aid/exam-students/nobody', '', {'no_limits': true})).$1, 404);

    // The cover can be lifted while the exam is open.
    await ask(b, 'POST', '/activities/$aid/open');
    final open = await settings();
    expect((open.monitor.coverOnBlur, open.monitor.watermark, open.monitor.canUncover), (true, true, true));
    final lift = await ask(b, 'PATCH', '/activities/$aid/exam-limits', '', {'cover_on_blur': false});
    expect(lift.$1, 200);
    expect(lift.$2, {'cover_on_blur': false});
    final after = await settings();
    expect((after.monitor.coverOnBlur, after.monitor.watermark, after.monitor.canUncover), (false, true, false));
  });

  test('the Take a Test exam says how to leave it', () async {
    for (final (english, title) in [
      (false, 'Take a Test 考試（按 Ctrl+Alt+Delete 離開）'),
      (true, 'Take a Test exam (Ctrl+Alt+Delete to leave)'),
    ]) {
      final b = DemoBackend(student: true, english: english);
      expect(mapOf((await ask(b, 'GET', '/activities/${DemoExam.tat.id}/exam-entry')).$2)['title'], title);
    }
  });

  test('only its own browser opens a locked exam', () async {
    for (final (inSeb, inTakeATest, pcLocked) in [
      (false, false, null),
      (true, false, null),
      (false, true, true),
      (false, true, false),
      (false, true, null),
      (false, false, true),
    ]) {
      final b = DemoBackend(student: true, inSeb: inSeb, inTakeATest: inTakeATest, takeATestSecure: () async => pcLocked);
      for (final e in DemoExam.values) {
        final s = SebStatus.fromJson(mapOf((await ask(b, 'GET', '/activities/${e.id}/seb/status')).$2));
        final reason = '$e $inSeb $inTakeATest $pcLocked';
        final locked = e != DemoExam.fullscreen;
        expect(s.satisfied, switch (e) {
          DemoExam.fullscreen => true,
          DemoExam.seb => inSeb,
          DemoExam.tat => inTakeATest && pcLocked == true,
        }, reason: reason);
        expect((s.mode, s.required), (locked ? SebMode.required : SebMode.off, locked), reason: reason);
        if (locked) expect((s.sebAvailable, s.tatAvailable), (e == DemoExam.seb, e == DemoExam.tat), reason: reason);
        expect(s.reason, e == DemoExam.tat && inTakeATest && pcLocked != true ? 'tat.insecure' : null, reason: reason);
      }
    }
  });

  test('whether Take a Test locked the PC is asked for each status', () async {
    var locked = false;
    final b = DemoBackend(student: true, inTakeATest: true, takeATestSecure: () async => locked);
    Future<bool> satisfied() async =>
        SebStatus.fromJson(mapOf((await ask(b, 'GET', '/activities/${DemoExam.tat.id}/seb/status')).$2)).satisfied;
    expect(await satisfied(), isFalse);
    locked = true;
    expect(await satisfied(), isTrue);
    locked = false;
    expect(await satisfied(), isFalse);
  });

  test('the buttons get links to the real programs', () async {
    for (final english in [false, true]) {
      final b = DemoBackend(student: true, english: english);
      final lang = english ? 'en' : 'zh';
      final seb = SebLaunch.fromJson(mapOf((await ask(b, 'POST', '/activities/${DemoExam.seb.id}/seb/launch')).$2));
      expect(seb.launchUrl, 'sebs://demo.invalid/demo/seb/exam-$lang.seb');
      expect(seb.downloadUrl, 'https://demo.invalid/seb/exam-$lang.seb');
      final tat = mapOf((await ask(b, 'POST', '/activities/${DemoExam.tat.id}/take-a-test/launch')).$2);
      expect(tat['launch_url'], demoTatLink(Uri.parse('https://demo.invalid/demo/'), english: english));
    }
    final here = DemoBackend(page: Uri.parse('http://localhost:8787/demo/?exam=seb#/x'));
    final seb = SebLaunch.fromJson(mapOf((await ask(here, 'POST', '/activities/${DemoExam.seb.id}/seb/launch')).$2));
    expect(seb.launchUrl, 'seb://localhost:8787/demo/seb/exam-zh.seb');
    for (final path in ['seb/launch', 'take-a-test/launch']) {
      final (status, body) = await ask(here, 'POST', '/activities/${DemoBackend.examId}/$path');
      expect((status, codeOf(body)), (403, 'client.errDemoReadOnly'), reason: path);
    }
  });

  test('the teacher\'s security page matches', () async {
    final b = DemoBackend();
    Future<SebSettings> settings(DemoExam e) async =>
        SebSettings.fromJson(mapOf((await ask(b, 'GET', '/activities/${e.id}/seb/settings')).$2));
    final seb = await settings(DemoExam.seb);
    expect((seb.mode, seb.tat.mode), (SebMode.required, SebMode.off));
    final tat = await settings(DemoExam.tat);
    expect((tat.mode, tat.tat.mode), (SebMode.off, SebMode.required));
    expect(tat.tatUrl, demoTatLink(Uri.parse('https://demo.invalid/demo/'), english: false));
    final full = await settings(DemoExam.fullscreen);
    expect((full.mode, full.tat.mode, full.monitor.enabled, full.monitor.fullscreen), (SebMode.off, SebMode.off, true, true));
    expect((seb.monitor.fullscreen, tat.monitor.fullscreen), (false, false));
    expect(seb.startUrl, endsWith('/exam/${DemoExam.seb.id}'));
    expect(seb.configKey, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect((tat.configKey, full.configKey), ('', ''));
  });

  test('the security page\'s monitor is the exam\'s own, fixed once it is played', () async {
    final b = DemoBackend();
    final path = '/activities/${DemoExam.fullscreen.id}';
    Future<(bool, bool, bool)> monitor() async {
      final m = SebSettings.fromJson(mapOf((await ask(b, 'GET', '$path/seb/settings')).$2)).monitor;
      return (m.enabled, m.fullscreen, m.locked);
    }

    expect(await monitor(), (true, true, false));
    for (final (exam, expected) in [
      ({'monitor_fullscreen': false}, (true, false, false)),
      ({'monitor': false, 'monitor_fullscreen': true}, (false, false, false)),
      ({'monitor': true, 'monitor_fullscreen': true}, (true, true, false)),
    ]) {
      expect((await ask(b, 'PUT', path, '', {'exam': exam})).$1, 200);
      expect(await monitor(), expected, reason: '$exam');
    }
    await ask(b, 'POST', '$path/open');
    expect(await monitor(), (true, true, true));
    await ask(b, 'POST', '$path/close');
    expect(await monitor(), (true, true, true));
  });

  test('the SEB exam\'s settings file is the demo\'s own; no other activity has one', () async {
    for (final (english, file) in [(false, 'seb/exam-zh.seb'), (true, 'seb/exam-en.seb')]) {
      final asked = <String>[];
      final api = Dio(BaseOptions(baseUrl: 'https://demo.invalid/api/v1', validateStatus: (_) => true))
        ..httpClientAdapter = DemoAdapter(
          DemoBackend(english: english),
          staticFile: (path) async {
            asked.add(path);
            return [1, 2];
          },
        );
      final res = await api.get<List<int>>('/activities/${DemoExam.seb.id}/seb/config', options: Options(responseType: ResponseType.bytes));
      expect(res.statusCode, 200);
      expect(res.data, [1, 2]);
      for (final id in [DemoExam.tat.id, DemoExam.fullscreen.id, DemoBackend.examId]) {
        final refused = await api.get<Object?>('/activities/$id/seb/config');
        expect((refused.statusCode, codeOf(refused.data)), (403, 'client.errDemoReadOnly'), reason: id);
      }
      expect(asked, [file]);
    }
  });

  test('a course copy counts the exams whose security has to be set up again', () async {
    final b = DemoBackend();
    Future<CourseCopyResult> copy(String cid) async =>
        CourseCopyStep.fromJson(mapOf((await ask(b, 'POST', '/courses/$cid/copy', '', {'title': 'Copy'})).$2)).result!;
    final first = await copy(demoCourseId);
    expect(first.sebNotCopied, 2);
    expect((await copy(first.courseId)).sebNotCopied, 0, reason: 'the copies have none');
    await ask(b, 'DELETE', '/activities/${DemoExam.seb.id}');
    expect((await copy(demoCourseId)).sebNotCopied, 1);
  });

  test('the live monitor shows a device Take a Test runs on', () {
    fakeAsync((async) {
      final b = DemoBackend(random: Random(7));
      final path = '/activities/${DemoExam.tat.id}';
      unawaited(ask(b, 'POST', '$path/open', '', const <String, dynamic>{}));
      async.elapse(const Duration(seconds: 15));
      late (int, Object?) res;
      unawaited(ask(b, 'GET', '$path/monitor').then((r) => res = r));
      async.flushMicrotasks();
      final entered = MonitorView.fromJson(mapOf(res.$2)).students.where((s) => s.devices.isNotEmpty);
      expect(entered, isNotEmpty);
      const ua =
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Edg/140.0.0.0';
      final l10n = AppLocalizationsEn();
      final seen = monitorDeviceLabel(l10n, client: 'web', os: monitorOsOf(ua), browser: monitorBrowserOf(ua));
      expect(seen, 'Web · Windows · Edge');
      expect({for (final s in entered) s.deviceLabel(l10n)}, {seen});
      unawaited(ask(b, 'POST', '$path/close'));
      async.elapse(const Duration(seconds: 5));
    });
  });

  test('the monitor takes printing, dropped text, several screens and the time per question', () async {
    final b = DemoBackend(student: true);
    final path = '/activities/${DemoExam.fullscreen.id}';
    final ids = [for (final i in mapOf((await ask(b, 'GET', path)).$2)['items'] as List) (i as Map)['id'] as String];
    Future<int> report(List<Map<String, Object?>> events) async {
      final (status, body) = await ask(b, 'POST', '$path/monitor-events', '', {'device_id': 'd', 'run_no': 1, 'events': events});
      expect(status, 200);
      return mapOf(body)['stored'] as int;
    }

    Map<String, Object?> items(int ms, int changes) => {
      'id': 'i$ms',
      'kind': 'items',
      'at': 1,
      'items': [
        {'item_id': ids.first, 'ms': ms, 'changes': changes},
      ],
    };
    expect(
      await report([
        {'id': 'p', 'kind': 'print', 'at': 1},
        {'id': 'd', 'kind': 'clipboard', 'action': 'drop', 'at': 2},
        {'id': 'di', 'kind': 'clipboard', 'action': 'drop', 'internal': true, 'at': 3},
        {'id': 's', 'kind': 'multi_screen', 'at': 4},
        items(40000, 2),
      ]),
      4,
      reason: 'the time per question is no event',
    );
    // An older report that comes late does not lower the totals.
    expect(await report([items(30000, 1)]), 0);

    final view = mapOf((await ask(b, 'GET', '$path/monitor')).$2);
    expect(((view['summary'] as Map)['suspicious'], signalsOf(view).values.fold(0, (a, n) => a + n)), (2, 4));
    // Time in UniCou's own picker is stored, but is no signal there.
    await report([
      {'id': 'pk', 'kind': 'picker', 'duration_ms': 1000, 'at': 5},
    ]);
    expect(signalsOf(mapOf((await ask(b, 'GET', '$path/monitor')).$2)), signalsOf(view));

    final seen = MonitorView.fromJson(view).events;
    expect(
      {for (final e in seen) e.id: (e.kind, e.action, e.suspicious)},
      {
        'p': ('print', null, true),
        'd': ('clipboard', 'drop', true),
        'di': ('clipboard', 'drop', false),
        's': ('multi_screen', null, false),
      },
    );

    await ask(b, 'POST', '$path/submission', '', {
      'answers': [
        for (final id in ids)
          {
            'item_id': id,
            'answer': {'options': <String>[]},
          },
      ],
    });
    final rows = (mapOf((await ask(b, 'GET', '$path/responses')).$2)['results'] as List).cast<Map<String, dynamic>>();
    final mine = {
      for (final r in rows.map(GradeEntry.fromJson))
        if (r.userId == mapOf((await ask(b, 'GET', '/me')).$2)['id']) r.itemId: (r.activeMs, r.changes),
    };
    expect(mine[ids.first], (40000, 2));
    expect(mine[ids.last], (null, null), reason: 'nothing was reported for it');
  });

  test('the exam already sat shows the new records and the time per question', () async {
    final b = DemoBackend();
    const path = '/activities/${DemoBackend.examId}';
    final view = mapOf((await ask(b, 'GET', '$path/monitor')).$2);
    final m = MonitorView.fromJson(view);
    expect({for (final e in m.events) '${e.kind}:${e.action}'}, containsAll(['print:null', 'clipboard:drop', 'multi_screen:null']));
    for (final s in m.students) {
      final marked = m.events.where((e) => e.userId == s.userId && e.suspicious);
      expect(s.suspiciousCount, marked.length, reason: s.displayName);
      expect(signalsOf(view)[s.userId], m.events.where((e) => e.userId == s.userId && e.kind != 'leave').length, reason: s.displayName);
    }
    expect(m.summary.suspicious, m.events.where((e) => e.suspicious).length);

    Future<List<GradeEntry>> answers(String path) async => [
      for (final r in mapOf((await ask(b, 'GET', '$path/responses')).$2)['results'] as List) GradeEntry.fromJson(mapOf(r)),
    ];
    final sat = await answers(path);
    expect(sat, isNotEmpty);
    expect(sat.every((r) => r.activeMs! > 0 && r.changes! > 0), isTrue);
    expect([for (final r in await answers(path)) r.activeMs], [for (final r in sat) r.activeMs], reason: 'the same each time');
    // Only a monitored exam has them.
    expect((await answers('/activities/${DemoBackend.questionId}')).every((r) => r.activeMs == null && r.changes == null), isTrue);
  });

  test('a paper is handed in and scored', () async {
    final b = DemoBackend(student: true);
    for (final e in DemoExam.values) {
      final path = '/activities/${e.id}';
      final opened = await ask(b, 'GET', path);
      final items = mapOf(opened.$2)['items'] as List;
      final (status, receipt) = await ask(b, 'POST', '$path/submission', '', {
        'answers': [
          for (final i in items.cast<Map<String, dynamic>>())
            {
              'item_id': i['id'],
              'answer': {
                'options': [((i['options'] as List).first as Map)['id']],
              },
            },
        ],
      });
      expect(status, anyOf(200, 201), reason: e.name);
      final score = mapOf(receipt)['early_score'] as Map;
      // The first option answers only the last question in full.
      expect((score['score'], score['max']), (10, 30), reason: e.name);
      expect(mapOf((await ask(b, 'GET', '$path/exam-entry')).$2)['state'], 'submitted', reason: e.name);
    }
  });
}
