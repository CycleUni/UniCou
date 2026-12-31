import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/demo/demo_world.dart';
import 'package:unicou_app/features/assignments/assignment_models.dart';
import 'package:unicou_app/features/clustering/reasons_repository.dart';
import 'package:unicou_app/features/exam/exam_models.dart';
import 'package:unicou_app/features/exam/score_correction_models.dart';
import 'package:unicou_app/features/learning/learning_repository.dart';
import 'package:unicou_app/shared/uploads/upload_repository.dart';

void main() {
  const cid = DemoBackend.courseId;
  final live = Uri.parse('wss://demo.invalid/api/v1/courses/$cid/live/ws');

  Future<(int, dynamic)> ask(DemoBackend b, String method, String path, [String query = '', Object? data]) =>
      b.handle(method, path, query, data);
  String? codeOf(dynamic body) => ((body as Map)['error'] as Map?)?['code'] as String?;

  test('files in memory: upload, download url, bytes, fallback PDF and 50 MB cap', () async {
    final b = DemoBackend();
    final (s1, ticketJson) = await ask(b, 'POST', '/uploads', '', {
      'purpose': 'assignment_brief',
      'course_id': cid,
      'content_type': 'application/pdf',
      'size': 4,
      'name': 'brief.pdf',
    });
    expect(s1, 201);
    final ticket = UploadTicket.fromJson(Map<String, dynamic>.from(ticketJson as Map), DateTime.now());
    expect(ticket.uploadUrl, '/api/v1/uploads/${ticket.fileId}');

    final payload = Uint8List.fromList([1, 2, 3, 4]);
    final (s2, _) = await ask(b, 'PUT', '/uploads/${ticket.fileId}', '', {'bytes': payload, 'content_type': 'application/pdf'});
    expect(s2, 201);
    final (s2b, dup) = await ask(b, 'PUT', '/uploads/${ticket.fileId}', '', {'bytes': payload});
    expect((s2b, codeOf(dup)), (409, 'upload.errAlreadyUploaded'));

    final (s3, urlJson) = await ask(b, 'POST', '/uploads/${ticket.fileId}/download-url');
    expect(s3, 200);
    expect((urlJson as Map)['url'], '/api/v1/files/${ticket.fileId}?t=demo');

    final (s4, gotBytes) = await ask(b, 'GET', '/files/${ticket.fileId}');
    expect(s4, 200);
    expect(gotBytes, payload);

    // Unknown id returns a valid one-page PDF.
    final (s5, pdf) = await ask(b, 'GET', '/files/demo-file');
    expect(s5, 200);
    expect(utf8.decode(pdf as List<int>), startsWith('%PDF-1.4'));

    // Exceeding 50 MB drops the oldest uploaded bytes first.
    final big = Uint8List(30 * 1024 * 1024);
    final tA =
        (await ask(b, 'POST', '/uploads', '', {'content_type': 'application/octet-stream', 'size': big.length, 'name': 'a.bin'})).$2 as Map;
    await ask(b, 'PUT', '/uploads/${tA['file_id']}', '', {'bytes': big});
    final tB =
        (await ask(b, 'POST', '/uploads', '', {'content_type': 'application/octet-stream', 'size': big.length, 'name': 'b.bin'})).$2 as Map;
    await ask(b, 'PUT', '/uploads/${tB['file_id']}', '', {'bytes': big});
    expect((await ask(b, 'GET', '/files/${tA['file_id']}')).$1, 404);
    expect((await ask(b, 'GET', '/files/${tB['file_id']}')).$1, 200);
  });

  test('assignments: create, edit with rev, auto submissions, grade, student submit & todo, feedback-first', () {
    fakeAsync((async) {
      final b = DemoBackend();
      late Map<String, dynamic> created;
      b
          .handle('POST', '/courses/$cid/assignments', '', {
            'title': 'Week 3 Essay',
            'body': 'Write 500 words',
            'status': 'published',
            'max_score': 100,
          })
          .then((r) {
            expect(r.$1, 201);
            created = Map<String, dynamic>.from(r.$2! as Map);
          });
      async.flushMicrotasks();
      final hw = Assignment.fromJson(created);
      expect(hw.title, 'Week 3 Essay');

      // Simulated student submissions arrive over the next minute.
      async.elapse(const Duration(seconds: 25));
      late List<SubmissionRow> subs;
      b.handle('GET', '/assignments/${hw.id}/submissions', '', null).then((r) {
        subs = [for (final row in (r.$2! as Map)['results'] as List) SubmissionRow.fromJson(Map<String, dynamic>.from(row as Map))];
      });
      async.flushMicrotasks();
      final submitted = subs.where((s) => s.submitted).toList();
      expect(submitted, isNotEmpty);

      // Grade one submission and check rev conflict on PATCH.
      b
          .handle('PUT', '/assignments/${hw.id}/submissions/${submitted.first.userId}/grade', '', {
            'score': 92.5,
            'feedback': 'Clear structure\nCheck citations',
          })
          .then((r) => expect(r.$1, 200));
      async.flushMicrotasks();

      b.handle('PATCH', '/assignments/${hw.id}', '', {'rev': 99, 'title': 'Stale'}).then((r) => expect(r.$1, 409));
      b.handle('PATCH', '/assignments/${hw.id}', '', {'rev': hw.rev, 'status': 'closed'}).then((r) => expect(r.$1, 200));
      b.handle('POST', '/assignments/${hw.id}/keep-files', '', null).then((r) => expect(r.$1, 200));
      b.handle('DELETE', '/assignments/${hw.id}', '', null).then((r) => expect(r.$1, 204));
      async.elapse(const Duration(seconds: 60));
    });
  });

  test('student assignment submission updates /me/home todo and feedback-first flow works', () async {
    final stu = DemoBackend(student: true);
    final (_, homeBefore) = await ask(stu, 'GET', '/me/home');
    final todoBefore = (homeBefore as Map)['todo'] as List;
    expect(todoBefore, hasLength(1));
    final dueId = (todoBefore.single as Map)['assignment_id'] as String;

    final (subStatus, _) = await ask(stu, 'PUT', '/assignments/$dueId/my-submission', '', {
      'file_ids': ['demo-file'],
    });
    expect(subStatus, 200);
    final (_, homeAfter) = await ask(stu, 'GET', '/me/home');
    expect((homeAfter as Map)['todo'], isEmpty);

    // Feedback-first on a closed, graded assignment.
    final teacher = DemoBackend();
    final (_, listJson) = await ask(teacher, 'GET', '/courses/$cid/assignments');
    final list = [for (final a in (listJson as Map)['results'] as List) Assignment.fromJson(Map<String, dynamic>.from(a as Map))];
    final target = list.first;
    final meId = teacher.world.roster.first['user_id'] as String;
    await ask(teacher, 'PUT', '/assignments/${target.id}/my-submission', '', {
      'file_ids': ['demo-file'],
    });
    await ask(teacher, 'PATCH', '/assignments/${target.id}', '', {'rev': target.rev, 'status': 'closed', 'max_score': 100});
    final (_, subsJson) = await ask(teacher, 'GET', '/assignments/${target.id}/submissions');
    for (final s in (subsJson as Map)['results'] as List) {
      if ((s as Map)['submitted'] == true) {
        await ask(teacher, 'PUT', '/assignments/${target.id}/submissions/${s['user_id']}/grade', '', {
          'score': 88,
          'feedback': 'Good argument\nAdd more data',
        });
      }
    }
    final until = DateTime.now().millisecondsSinceEpoch + 86400000;
    final (rStatus, ovJson) = await ask(teacher, 'PUT', '/assignments/${target.id}/feedback-first', '', {
      'until': until,
      'allow_revision': false,
    });
    expect(rStatus, 200);
    expect(RevealOverview.fromJson(Map<String, dynamic>.from(ovJson as Map)).enabled, isTrue);
    expect((await ask(teacher, 'POST', '/assignments/${target.id}/feedback-first/remind')).$1, 200);

    final (oStatus, viewJson) = await ask(teacher, 'PUT', '/assignments/${target.id}/my-feedback/open');
    expect(oStatus, 200);
    final view = RevealView.fromJson(Map<String, dynamic>.from(viewJson as Map));
    expect(view.points, ['Good argument', 'Add more data']);

    final (respStatus, respJson) = await ask(teacher, 'PUT', '/assignments/${target.id}/my-feedback/response', '', {
      'point': 'Add more data',
      'note': 'I will add two more charts to section three.',
    });
    expect(respStatus, 200);
    expect(RevealView.fromJson(Map<String, dynamic>.from(respJson as Map)).revealed, isTrue);
    expect((await ask(teacher, 'PUT', '/assignments/${target.id}/feedback-first/replies/$meId', '', {'result': 'accepted'})).$1, 200);
    expect((await ask(teacher, 'DELETE', '/assignments/${target.id}/feedback-first')).$1, 204);
  });

  test('peer review: targets, reviews, live events and results', () {
    fakeAsync((async) {
      final b = DemoBackend(student: true);
      final groups = b.world.answer('GET', '/courses/$cid/groups', const {}, const {})!.$2! as Map;
      final mine = ((groups['groups'] as List).single as Map)['id'] as String;
      expect(mine, 'demo-group-0', reason: 'the group the peer page calls mine');
      const others = ['demo-group-1', 'demo-group-2'];
      final frames = <Map<String, dynamic>>[];
      final c = b.connect(live, const []);
      c.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));
      async.flushMicrotasks();

      unawaited(b.handle('POST', '/activities/${DemoWorld.peerId}/open', '', const <String, dynamic>{}));
      async.flushMicrotasks();

      b
          .handle('PUT', '/activities/${DemoWorld.peerId}/peer/targets', '', {
            'group_ids': [mine, others.first],
          })
          .then((r) => expect(r.$1, 200));
      async.flushMicrotasks();
      expect(frames.map((f) => f['type']), contains('peer.targets'));

      // Own group is refused with peer.errOwnGroup; non-target with peer.errNotTarget.
      b
          .handle('POST', '/activities/${DemoWorld.peerId}/peer-reviews', '', {'target_group_id': mine, 'scores': const <Object>[]})
          .then((r) => expect((r.$1, codeOf(r.$2)), (409, 'peer.errOwnGroup')));
      b
          .handle('POST', '/activities/${DemoWorld.peerId}/peer-reviews', '', {'target_group_id': others.last, 'scores': const <Object>[]})
          .then((r) => expect((r.$1, codeOf(r.$2)), (409, 'peer.errNotTarget')));

      b
          .handle('POST', '/activities/${DemoWorld.peerId}/peer-reviews', '', {
            'target_group_id': others.first,
            'scores': [
              {'criterion_id': 'demo-c1', 'score': 5, 'comment': 'Well done'},
            ],
          })
          .then((r) => expect(r.$1, 200));
      async.flushMicrotasks();
      expect(frames.map((f) => f['type']), contains('peer.reviewed'));

      b.handle('GET', '/activities/${DemoWorld.peerId}/peer/results', '', null).then((r) {
        expect(r.$1, 200);
        expect((r.$2 as Map)['reviewer_count'], 1);
      });
      async.elapse(const Duration(seconds: 60));
      b.handle('GET', '/activities/${DemoWorld.peerId}/peer/results', '', null).then((r) {
        expect((r.$2 as Map)['reviewer_count'], greaterThan(20), reason: 'the class rates the open groups too');
      });
      async.flushMicrotasks();
      expect(async.periodicTimerCount, 0);
      c.close();
    });
  });

  test('exam tools: windows, corrections and grading non-recorded exams', () async {
    final b = DemoBackend();
    const examId = DemoBackend.examId;
    final uid = b.world.roster[1]['user_id'] as String;
    final uid2 = b.world.roster[2]['user_id'] as String;

    final (ws1, winViewJson) = await ask(b, 'GET', '/activities/$examId/windows');
    expect(ws1, 200);
    expect(ExamWindowsView.fromJson(Map<String, dynamic>.from(winViewJson as Map)).activityId, examId);

    final (pw1, winJson) = await ask(b, 'PUT', '/activities/$examId/windows/$uid', '', {
      'extra_sec': 900,
      'reason': 'accommodation',
      'note': 'Extra time',
    });
    expect(pw1, 200);
    final win = ExamWindow.fromJson(Map<String, dynamic>.from(winJson as Map));
    expect((await ask(b, 'PUT', '/activities/$examId/windows/$uid', '', {'extra_sec': 600, 'reason': 'other', 'rev': 99})).$1, 409);
    expect(
      (await ask(b, 'POST', '/activities/$examId/windows:bulk', '', {
        'user_ids': [uid2],
        'extra_sec': 300,
        'reason': 'leave',
      })).$1,
      200,
    );
    expect((await ask(b, 'DELETE', '/activities/$examId/windows/$uid')).$1, 204);
    expect(win.extraSec, 900);

    // Corrections preview -> apply -> read back.
    final (_, examJson) = await ask(b, 'GET', '/activities/$examId');
    final itemId = (((examJson as Map)['items'] as List).first as Map)['id'] as String;
    final (ps, prevJson) = await ask(b, 'POST', '/activities/$examId/items/$itemId/corrections:preview', '', {
      'change': {'op': 'full_credit'},
      'override_manual': const <String>[],
    });
    expect(ps, 200);
    final preview = CorrectionPreview.fromJson(Map<String, dynamic>.from(prevJson as Map));
    expect(
      (await ask(b, 'POST', '/activities/$examId/items/$itemId/corrections', '', {
        'change': {'op': 'full_credit'},
        'override_manual': const <String>[],
        'reason': 'Ambiguous wording',
        'digest': preview.digest,
      })).$1,
      200,
    );

    final (cs, corrJson) = await ask(b, 'GET', '/activities/$examId/corrections');
    expect(cs, 200);
    final corrs = [for (final c in (corrJson as Map)['results'] as List) ScoreCorrection.fromJson(Map<String, dynamic>.from(c as Map))];
    expect(corrs.single.reason, 'Ambiguous wording');

    // Appeals (SDD §22.58.7): asked, listed, answered, switched off.
    final asked = await ask(b, 'POST', '/activities/$examId/items/$itemId/appeals', '', {'category': 'key', 'text': 'Please look again.'});
    expect(asked.$1, 201);
    final id = (asked.$2 as Map)['id'];
    expect((await ask(b, 'PATCH', '/activities/$examId/appeals/$id', '', {'decision': 'accepted', 'text': ''})).$1, 200);
    expect((await ask(b, 'PUT', '/activities/$examId/appeal-settings', '', {'enabled': false})).$1, 200);
    final (ls, listed) = await ask(b, 'GET', '/activities/$examId/appeals');
    expect(ls, 200);
    final appeals = [for (final a in (listed as Map)['results'] as List) ExamAppeal.fromJson(Map<String, dynamic>.from(a as Map))];
    expect((listed['enabled'], appeals.single.status), (false, 'accepted'));
  });

  test('learning tools: two votes, reasons, confidence, the decision card and the question that checks it', () {
    fakeAsync((async) {
      final b = DemoBackend(random: Random(11), clock: () => DateTime(2026, 12, 20, 10).add(async.elapsed));
      DemoJson call(String method, String path, [Object? data]) {
        late (int, Object?) answer;
        unawaited(b.handle(method, path, '', data).then((r) => answer = r));
        async.flushMicrotasks();
        expect(answer.$1, lessThan(300), reason: '$method $path: ${answer.$2}');
        return Map<String, dynamic>.from(answer.$2! as Map);
      }

      String question(String prompt) =>
          call('POST', '/courses/${DemoBackend.courseId}/activities', {
                'kind': 'question',
                'items': [
                  {
                    'type': 'single',
                    'prompt': prompt,
                    'options': [
                      {'label': 'A', 'is_correct': true},
                      {'label': 'B', 'is_correct': false},
                      {'label': 'C', 'is_correct': false},
                    ],
                  },
                ],
              })['id']
              as String;
      final aid = question('First'), check = question('Check');
      final suggestions = [
        for (final s in call('GET', '/activities/$aid/transfer/suggestions')['suggestions'] as List)
          TransferSuggestion.fromJson(Map<String, dynamic>.from(s as Map)),
      ];
      expect(suggestions.map((s) => s.activityId), contains(check));

      call('PUT', '/activities/$aid/reasons', {'enabled': true});
      call('PUT', '/activities/$aid/learning', {'confidence': true, 'transfer_activity_id': check});
      call('POST', '/activities/$aid/open', const <String, dynamic>{});
      async.elapse(const Duration(seconds: 25));

      call('POST', '/activities/$aid/decision');
      final card = DecisionCard.fromJson(Map<String, dynamic>.from(call('GET', '/activities/$aid/decision')['card'] as Map));
      expect(card.answered, greaterThan(20));
      expect(card.teacherAction, isNull);
      call('POST', '/activities/$aid/decision/action', {'action': 'discuss'});
      var report = LearningReport.fromJson(call('GET', '/activities/$aid/learning'));
      expect(report.twoRounds, isTrue);
      expect(report.second, isNull, reason: 'the class is still talking');

      call('POST', '/activities/$aid/rounds', {'action': 'revote'});
      async.elapse(const Duration(seconds: 20));
      report = LearningReport.fromJson(call('GET', '/activities/$aid/learning'));
      expect(report.first!.answered, card.answered);
      expect(report.second!.correct, greaterThan(report.first!.correct!));
      expect(report.quadrants, isNotNull);

      call('POST', '/activities/$aid/decision');
      expect(call('POST', '/activities/$aid/decision/action', {'action': 'verify'})['verify_activity_id'], check);
      async.elapse(const Duration(seconds: 25));
      expect(call('GET', '/activities/$aid')['status'], 'closed');
      final reasons = ReasonsReport.fromJson(call('GET', '/activities/$aid/reasons'));
      expect(reasons.reasons.length, greaterThan(5));
      call('POST', '/activities/$check/close');
      async.elapse(const Duration(seconds: 2));
      expect((call('GET', '/activities/$check/decision')['repair'] as Map)['verdict'], isNotNull);
      expect(LearningReport.fromJson(call('GET', '/activities/$aid/learning')).transfer!.matched, greaterThan(10));
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('the recorded exam: same statistics as recorded, and a grade or a correction changes them', () async {
    final b = DemoBackend();
    const aid = DemoBackend.examId;
    Future<DemoJson> stats() async => Map<String, dynamic>.from((await ask(b, 'GET', '/activities/$aid/exam-stats')).$2! as Map);
    final recorded = b.world.recorded('/activities/$aid/exam-stats')! as Map;
    final before = await stats();
    for (final k in ['average', 'median', 'max', 'min', 'stdev', 'submitted_count', 'graded_count', 'total_points']) {
      expect(before[k], recorded[k], reason: k);
    }

    final row = (((await ask(b, 'GET', '/activities/$aid/responses')).$2! as Map)['results'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((r) => r['graded_at'] != null && (r['score'] as num) > 0);
    double total(DemoJson s) =>
        ((s['students'] as List).cast<Map<String, dynamic>>().singleWhere((x) => x['user_id'] == row['user_id'])['total_score'] as num)
            .toDouble();
    final path = '/responses/${row['response_id']}/grade';
    expect((await ask(b, 'PATCH', path, '', {'score': 0, 'rev': 99})).$1, 409);
    expect((await ask(b, 'PATCH', path, '', {'score': 0, 'rev': row['grade_rev']})).$1, 200);
    expect(total(await stats()), total(before) - (row['score'] as num));
    final (_, bulk) = await ask(b, 'POST', '/activities/$aid/grades:bulk', '', {
      'grades': [
        {'response_id': row['response_id'], 'score': row['score'], 'rev': (row['grade_rev'] as int) + 1},
        {'response_id': row['response_id'], 'score': 1, 'rev': 0},
      ],
    });
    final graded = BulkGradeResult.fromJson(Map<String, dynamic>.from(bulk as Map));
    expect((graded.updated, graded.conflicts.length), (1, 1));
    expect(total(await stats()), total(before));

    final item = (before['items'] as List).cast<Map<String, dynamic>>().first;
    final url = '/activities/$aid/items/${item['item_id']}/corrections';
    const change = {
      'change': {'op': 'full_credit'},
    };
    // The key it already has changes nothing.
    final paper = ((await ask(b, 'GET', '/activities/$aid')).$2! as Map)['items'] as List;
    final options = (paper.firstWhere((x) => (x as Map)['id'] == item['item_id']) as Map)['options'] as List;
    final same = {
      'change': {
        'op': 'set_key',
        'option_ids': [
          for (final o in options)
            if ((o as Map)['is_correct'] == true) o['id'],
        ],
      },
    };
    final again = CorrectionPreview.fromJson(Map<String, dynamic>.from((await ask(b, 'POST', '$url:preview', '', same)).$2! as Map));
    final preview = CorrectionPreview.fromJson(Map<String, dynamic>.from((await ask(b, 'POST', '$url:preview', '', change)).$2! as Map));
    expect((again.noChange, preview.noChange), (true, false));
    final wrong = (item['answered_count'] as int) - (item['correct_count'] as int);
    expect(
      [
        for (final k in ['papers', 'changed', 'up', 'down']) preview.count(k),
      ],
      [28, wrong + preview.count('blank'), wrong + preview.count('blank'), 0],
    );
    expect(preview.students.where((s) => s.totalChanged).length, preview.count('changed'));
    expect((await ask(b, 'POST', url, '', {...change, 'reason': 'Ambiguous', 'digest': 'old'})).$1, 409);
    expect((await ask(b, 'POST', url, '', {...change, 'reason': 'Ambiguous', 'digest': preview.digest})).$1, 200);
    expect((await stats())['average'] as double, greaterThan(before['average'] as double));

    // An answer marked by hand keeps its mark, unless the teacher picks it.
    final essay = '/activities/$aid/items/${row['item_id']}/corrections:preview';
    Future<CorrectionPreview> essayPreview(List<Object?> picked) async => CorrectionPreview.fromJson(
      Map<String, dynamic>.from((await ask(b, 'POST', essay, '', {...change, 'override_manual': picked})).$2! as Map),
    );
    final kept = await essayPreview(const []);
    expect(kept.count('manual_kept'), greaterThan(0));
    final one = kept.students.firstWhere((s) => s.manual != null);
    expect(one.totalChanged, isFalse);
    final picked = await essayPreview([one.manual!.responseId]);
    expect(picked.students.singleWhere((s) => s.userId == one.userId).totalChanged, isTrue);
  });
}
