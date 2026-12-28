import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/demo/demo_exams.dart';

void main() {
  final base = Uri.parse('https://unicou.app/demo/');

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
    expect(demoStartPath(Uri.parse('$base?quit=seb#/home')), isNull);
    expect(demoStartPath(Uri.parse('$base?quit=x')), isNull);
    expect(demoStartPath(Uri.parse('$base?exam=nope')), isNull);
    expect(demoStartPath(base), isNull);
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
}
