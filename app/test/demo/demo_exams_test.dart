import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/demo/demo_exams.dart';
import 'package:unicou_app/features/seb/seb_repository.dart';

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
      expect((entry['monitor'], entry['monitor_fullscreen']), (true, e == DemoExam.fullscreen), reason: e.name);
      for (final (b, status) in [(student, 'open'), (teacher, 'ready')]) {
        final a = mapOf((await ask(b, 'GET', '/activities/${e.id}')).$2);
        expect(a['status'], status, reason: e.name);
        expect((a['exam'] as Map)['monitor_fullscreen'], e == DemoExam.fullscreen, reason: e.name);
      }
      final items = mapOf((await ask(teacher, 'GET', '/activities/${e.id}')).$2)['items'] as List;
      expect([for (final i in items) (i as Map)['type']], ['single', 'multi', 'single']);
      expect([for (final i in items) (i as Map)['points']], [10, 10, 10]);
      for (final i in items) {
        expect(((i as Map)['options'] as List).where((o) => (o as Map)['is_correct'] == true), isNotEmpty);
      }
    }
  });

  test('only its own browser opens a locked exam', () async {
    for (final (inSeb, inTakeATest) in [(false, false), (true, false), (false, true)]) {
      final b = DemoBackend(student: true, inSeb: inSeb, inTakeATest: inTakeATest);
      for (final e in DemoExam.values) {
        final s = SebStatus.fromJson(mapOf((await ask(b, 'GET', '/activities/${e.id}/seb/status')).$2));
        final reason = '$e $inSeb $inTakeATest';
        final locked = e != DemoExam.fullscreen;
        expect(s.satisfied, switch (e) {
          DemoExam.fullscreen => true,
          DemoExam.seb => inSeb,
          DemoExam.tat => inTakeATest,
        }, reason: reason);
        expect((s.mode, s.required), (locked ? SebMode.required : SebMode.off, locked), reason: reason);
        if (locked) expect((s.sebAvailable, s.tatAvailable), (e == DemoExam.seb, e == DemoExam.tat), reason: reason);
        expect(s.reason, isNull, reason: reason);
      }
    }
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
      expect((mapOf(receipt)['early_score'] as Map)['max'], 30, reason: e.name);
      expect(mapOf((await ask(b, 'GET', '$path/exam-entry')).$2)['state'], 'submitted', reason: e.name);
    }
  });
}
