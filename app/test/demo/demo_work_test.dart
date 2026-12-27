import 'dart:convert';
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
      final b = DemoBackend();
      final frames = <Map<String, dynamic>>[];
      final c = b.connect(live, const []);
      c.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));
      async.flushMicrotasks();

      // Open the peer activity in world state so peer endpoints accept live writes.
      final peerAct = b.world.answer('GET', '/activities/${DemoWorld.peerId}', const {}, const {})!.$2! as Map;
      peerAct['status'] = 'open';

      b
          .handle('PUT', '/activities/${DemoWorld.peerId}/peer/targets', '', {
            'group_ids': ['demo-group-0', 'demo-group-1'],
          })
          .then((r) => expect(r.$1, 200));
      async.flushMicrotasks();
      expect(frames.map((f) => f['type']), contains('peer.targets'));

      // Own group is refused with peer.errOwnGroup; non-target with peer.errNotTarget.
      b
          .handle('POST', '/activities/${DemoWorld.peerId}/peer-reviews', '', {
            'target_group_id': 'demo-group-0',
            'scores': const <Object>[],
          })
          .then((r) => expect((r.$1, codeOf(r.$2)), (409, 'peer.errOwnGroup')));
      b
          .handle('POST', '/activities/${DemoWorld.peerId}/peer-reviews', '', {
            'target_group_id': 'demo-group-2',
            'scores': const <Object>[],
          })
          .then((r) => expect((r.$1, codeOf(r.$2)), (409, 'peer.errNotTarget')));

      b
          .handle('POST', '/activities/${DemoWorld.peerId}/peer-reviews', '', {
            'target_group_id': 'demo-group-1',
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

    // Non-recorded exam bulk grading.
    final quiz = (await ask(b, 'GET', '/activities/${DemoWorld.quizId}')).$2 as Map;
    quiz['kind'] = 'exam';
    final (_, resps) = await ask(b, 'GET', '/activities/${DemoWorld.quizId}/responses');
    final firstResp = ((resps as Map)['results'] as List).first as Map;
    final (bs, bulkJson) = await ask(b, 'POST', '/activities/${DemoWorld.quizId}/grades:bulk', '', {
      'grades': [
        {'response_id': firstResp['response_id'], 'score': 5, 'rev': 0},
      ],
    });
    expect(bs, 200);
    expect(BulkGradeResult.fromJson(Map<String, dynamic>.from(bulkJson as Map)).updated, 1);
    final (_, respsAfter) = await ask(b, 'GET', '/activities/${DemoWorld.quizId}/responses');
    final parsed = GradeEntry.fromJson(Map<String, dynamic>.from(((respsAfter as Map)['results'] as List).first as Map));
    expect(parsed.score, 5);
  });

  test('learning tools: reasons, confidence, rounds, transfer and decision card', () async {
    final b = DemoBackend();
    const aid = DemoWorld.quizId;
    final act = (await ask(b, 'GET', '/activities/$aid')).$2 as Map;
    act['status'] = 'closed';

    expect((await ask(b, 'PUT', '/activities/$aid/reasons', '', {'enabled': true})).$1, 200);
    final reasons = ReasonsReport.fromJson(Map<String, dynamic>.from((await ask(b, 'GET', '/activities/$aid/reasons')).$2 as Map));
    expect(reasons.enabled, isTrue);
    expect(reasons.reasons, isNotEmpty);

    expect((await ask(b, 'PUT', '/activities/$aid/learning', '', {'confidence': true})).$1, 200);
    final report = LearningReport.fromJson(Map<String, dynamic>.from((await ask(b, 'GET', '/activities/$aid/learning')).$2 as Map));
    expect(report.confidence, isTrue);

    // The recorded bank has no ready question with a key: this draft becomes one.
    ((await ask(b, 'GET', '/activities/01a28be0-9bac-7043-8f61-940575e7621e')).$2 as Map)['status'] = 'ready';
    final (_, sugJson) = await ask(b, 'GET', '/activities/$aid/transfer/suggestions');
    final suggestions = [
      for (final s in (sugJson as Map)['suggestions'] as List) TransferSuggestion.fromJson(Map<String, dynamic>.from(s as Map)),
    ];
    expect(suggestions, isNotEmpty);

    act['status'] = 'open';
    expect((await ask(b, 'POST', '/activities/$aid/rounds', '', {'action': 'discuss', 'discussion_sec': 60})).$1, 200);
    expect((await ask(b, 'POST', '/activities/$aid/rounds', '', {'action': 'revote'})).$1, 200);

    final (ds, decJson) = await ask(b, 'POST', '/activities/$aid/decision');
    expect(ds, 200);
    final card = DecisionCard.fromJson(Map<String, dynamic>.from((decJson as Map)['card'] as Map));
    expect(card.answered, greaterThan(0));

    expect((await ask(b, 'POST', '/activities/$aid/decision/action', '', {'action': 'ignore'})).$1, 200);
    final saved = DecisionCard.fromJson(
      Map<String, dynamic>.from(((await ask(b, 'GET', '/activities/$aid/decision')).$2 as Map)['card'] as Map),
    );
    expect(saved.teacherAction, 'ignored');
  });
}
