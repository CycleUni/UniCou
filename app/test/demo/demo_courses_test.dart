import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/demo/demo_world.dart';
import 'package:unicou_app/features/courses/course_copy.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/friends/friends_repository.dart';
import 'package:unicou_app/features/roster/groups_repository.dart';
import 'package:unicou_app/features/roster/roster_repository.dart';

void main() {
  const cid = DemoBackend.courseId;

  Future<(int, dynamic)> ask(DemoBackend b, String method, String path, [String query = '', Object? data]) =>
      b.handle(method, path, query, data);
  String? codeOf(dynamic body) => ((body as Map)['error'] as Map?)?['code'] as String?;

  test('courses: create, patch with rev, meetings, periods, join code, archive, copy, sample, delete', () async {
    final b = DemoBackend(clock: () => DateTime.utc(2027, 3, 10));

    // Create course -> appears in list, detail, home.
    final (s1, createdBody) = await ask(b, 'POST', '/courses', '', {'title': 'Product Design', 'description': 'Studio'});
    expect(s1, 201);
    final created = CourseDetail.fromJson(createdBody as Map<String, dynamic>);
    expect(created.title, 'Product Design');
    expect(created.joinCodeEnabled, isTrue);

    final (_, listBody) = await ask(b, 'GET', '/courses');
    final list = [for (final c in (listBody as Map)['results'] as List) CourseSummary.fromJson(c as Map<String, dynamic>)];
    expect(list.map((c) => c.id), contains(created.id));

    // Meetings & periods.
    final weekday = DateTime.fromMillisecondsSinceEpoch(b.world.now() + 8 * 3600000, isUtc: true).weekday;
    final (sMeet, meetBody) = await ask(b, 'PUT', '/courses/${created.id}/meetings', '', {
      'meetings': [
        {'weekday': weekday, 'period_from': 1, 'period_to': 2, 'location': 'Room 101'},
      ],
    });
    expect(sMeet, 200);
    final tt = CourseTimetable.fromJson(meetBody as Map<String, dynamic>);
    expect(tt.meetings.single.location, 'Room 101');

    final (_, homeBody) = await ask(b, 'GET', '/me/home');
    expect(((homeBody as Map)['today'] as List).map((e) => (e as Map)['course_id']), contains(created.id));

    // Periods: reject if existing meeting out of range, else accept and reset.
    expect(
      (await ask(b, 'PUT', '/courses/${created.id}/periods', '', {
        'periods': created.periods.periods.take(2).map((p) => p.toJson()).toList(),
      })).$1,
      400,
    );
    expect(
      (await ask(b, 'PUT', '/courses/${created.id}/periods', '', {
        'periods': created.periods.periods.take(4).map((p) => p.toJson()).toList(),
      })).$1,
      200,
    );
    expect((await ask(b, 'DELETE', '/courses/${created.id}/periods')).$1, 200);

    // Patch & rev conflict.
    final (sPatch, patchedBody) = await ask(b, 'PATCH', '/courses/${created.id}', '', {'rev': 0, 'title': 'Product Design II'});
    expect(sPatch, 200);
    expect(CourseDetail.fromJson(patchedBody as Map<String, dynamic>).title, 'Product Design II');
    expect((await ask(b, 'PATCH', '/courses/${created.id}', '', {'rev': 0, 'title': 'Stale'})).$1, 409);

    // Join code reset/disable.
    final (sJc, jcBody) = await ask(b, 'POST', '/courses/${created.id}/join-code');
    expect(sJc, 200);
    expect((jcBody as Map)['join_code'], isNotEmpty);
    expect((await ask(b, 'DELETE', '/courses/${created.id}/join-code')).$1, 204);

    // Archive & unarchive.
    expect(CourseDetail.fromJson((await ask(b, 'POST', '/courses/${created.id}/archive')).$2 as Map<String, dynamic>).isArchived, isTrue);
    expect(
      CourseDetail.fromJson((await ask(b, 'POST', '/courses/${created.id}/unarchive')).$2 as Map<String, dynamic>).isArchived,
      isFalse,
    );

    // Copy course.
    final (sCopy, copyBody) = await ask(b, 'POST', '/courses/$cid/copy', '', {'title': 'Copied Marketing'});
    expect(sCopy, 201);
    final copyStep = CourseCopyStep.fromJson(copyBody as Map<String, dynamic>);
    expect(copyStep.result?.title, 'Copied Marketing');
    expect(copyStep.result?.activities, greaterThan(0));

    // Sample course create (201 then 200) & delete.
    final (sSamp1, samp1) = await ask(b, 'POST', '/courses/sample');
    expect(sSamp1, 201);
    final sampleCourse = CourseDetail.fromJson(samp1 as Map<String, dynamic>);
    expect(sampleCourse.isSample, isTrue);
    expect((await ask(b, 'POST', '/courses/sample')).$1, 200);
    expect((await ask(b, 'DELETE', '/courses/${sampleCourse.id}/sample')).$1, 204);
    expect((await ask(b, 'GET', '/courses/${sampleCourse.id}')).$1, 404);

    // Deleting main course is refused; deleting created course succeeds.
    final (sDelMain, delMainBody) = await ask(b, 'DELETE', '/courses/$cid');
    expect((sDelMain, codeOf(delMainBody)), (403, 'client.errDemoReadOnly'));
    expect((await ask(b, 'DELETE', '/courses/${created.id}')).$1, 204);
    expect((await ask(b, 'GET', '/courses/${created.id}')).$1, 404);
  });

  test('a new course gets its students once its page is open; none come when the code is off', () {
    fakeAsync((async) {
      final b = DemoBackend(clock: () => DateTime.utc(2027, 3, 10).add(async.elapsed));
      Map<String, dynamic> call(String method, String path, [Object? data]) {
        late Object? body;
        unawaited(b.handle(method, path, '', data).then((r) => body = r.$2));
        async.flushMicrotasks();
        return body == null ? const {} : Map<String, dynamic>.from(body! as Map);
      }

      void open(String cid) {
        final c = b.connect(Uri.parse('wss://demo.invalid/api/v1/courses/$cid/live/ws'), const []);
        unawaited(c.stream.drain<void>());
        c.send(jsonEncode({'type': 'hello', 'data': <String, dynamic>{}}));
        async.elapse(const Duration(seconds: 15));
      }

      final cid = call('POST', '/courses', {'title': 'New'})['id'] as String;
      async.elapse(const Duration(seconds: 15));
      expect(call('GET', '/courses/$cid')['student_count'], 0);
      open(cid);
      expect(call('GET', '/courses/$cid')['student_count'], 24);
      expect((call('GET', '/courses/$cid/members')['results'] as List).length, 24);

      final shut = call('POST', '/courses', {'title': 'Shut'})['id'] as String;
      call('DELETE', '/courses/$shut/join-code');
      open(shut);
      expect(call('GET', '/courses/$shut')['student_count'], 0);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('courses: join by DEMO2026, existing code, wrong code, leave, copy-activities, question-picks', () async {
    final b = DemoBackend(student: true);

    // Wrong code -> courses.errJoinCodeInvalid.
    final (sBad, badBody) = await ask(b, 'POST', '/courses/join', '', {'code': 'NOPE99'});
    expect((sBad, codeOf(badBody)), (404, 'courses.errJoinCodeInvalid'));

    // DEMO2026 -> joins new course and appears in list.
    final (sJoin, joinBody) = await ask(b, 'POST', '/courses/join', '', {'code': 'DEMO2026', 'student_no': 'S999'});
    expect(sJoin, 201);
    final joinedId = (joinBody as Map)['course_id'] as String;
    expect(joinBody['already_member'], isFalse);
    expect((await ask(b, 'POST', '/courses/join', '', {'code': 'DEMO2026'})).$1, 200);

    // Leave course -> disappears from list, can rejoin.
    expect((await ask(b, 'POST', '/courses/$joinedId/leave')).$1, 204);
    final (_, coursesAfterLeave) = await ask(b, 'GET', '/courses');
    expect(((coursesAfterLeave as Map)['results'] as List).map((c) => (c as Map)['id']), isNot(contains(joinedId)));
    expect((await ask(b, 'POST', '/courses/join', '', {'code': 'DEMO2026'})).$1, 201);

    // Teacher: question-sources, copy-activities, question-picks.
    final bt = DemoBackend();
    final (_, targetBody) = await ask(bt, 'POST', '/courses', '', {'title': 'Target'});
    final targetId = (targetBody as Map)['id'] as String;
    final (_, srcBody) = await ask(bt, 'GET', '/courses/$targetId/question-sources');
    expect(((srcBody as Map)['results'] as List).map((s) => (s as Map)['id']), contains(cid));

    final (sCopyAct, copyActBody) = await ask(bt, 'POST', '/courses/$targetId/copy-activities', '', {
      'source_course_id': cid,
      'activity_ids': [DemoBackend.questionId],
    });
    expect(sCopyAct, 201);
    expect((copyActBody as Map)['results'], hasLength(1));

    final (_, qDetail) = await ask(bt, 'GET', '/activities/${DemoBackend.questionId}');
    final itemId = (((qDetail as Map)['items'] as List).first as Map)['id'] as String;
    final (sPick, pickBody) = await ask(bt, 'POST', '/courses/$targetId/question-picks', '', {
      'source_course_id': cid,
      'item_ids': [itemId],
    });
    expect(sPick, 200);
    expect((((pickBody as Map)['items'] as List).single as Map)['source'], containsPair('course_id', cid));
  });

  test('people: members query/add/patch/delete/reorder/student-no, invites, roster-imports, roster-list, freeze', () async {
    final b = DemoBackend();
    final (_, created) = await ask(b, 'POST', '/courses', '', {'title': 'Roster Course'});
    final newCid = (created as Map)['id'] as String;

    // Add member -> pending invite, student_count updates.
    final (sAdd, addBody) = await ask(b, 'POST', '/courses/$newCid/members', '', {
      'email': 'alice@stu.demo.edu.tw',
      'display_name': 'Alice',
      'student_no': 'B113001',
    });
    expect(sAdd, 201);
    final aliceId = (addBody as Map)['user_id'] as String;

    final (_, membersBody) = await ask(b, 'GET', '/courses/$newCid/members', 'search=alice');
    final members = [for (final m in (membersBody as Map)['results'] as List) Member.fromJson(m as Map<String, dynamic>)];
    expect(members.single.userId, aliceId);
    expect(members.single.activated, isFalse);
    expect(InviteSummary.fromJson(membersBody['invites']).pending, 1);
    expect(CourseDetail.fromJson((await ask(b, 'GET', '/courses/$newCid')).$2 as Map<String, dynamic>).studentCount, 1);

    // Renew invite.
    final (sRen, renBody) = await ask(b, 'POST', '/courses/$newCid/members/$aliceId/invite/renew');
    expect(sRen, 200);
    expect(InviteRenewal.fromJson(renBody as Map<String, dynamic>).renewed, 1);

    // File import -> fixed 3 new students -> commit -> diffs & student_count.
    final (sPrev, prevBody) = await ask(b, 'POST', '/courses/$newCid/roster-imports', '', {'csv': 'dummy'});
    expect(sPrev, 201);
    final preview = ImportPreview.fromJson(prevBody as Map<String, dynamic>);
    expect(preview.rows, hasLength(3));
    expect((await ask(b, 'POST', '/roster-imports/${preview.importId}/commit')).$1, 200);
    expect(CourseDetail.fromJson((await ask(b, 'GET', '/courses/$newCid')).$2 as Map<String, dynamic>).studentCount, 4);

    final (_, diffsBody) = await ask(b, 'GET', '/courses/$newCid/roster-diffs');
    final diffs = [for (final d in (diffsBody as Map)['results'] as List) RosterDiff.fromJson(d as Map<String, dynamic>)];
    expect(diffs.single.added, hasLength(3));

    // Reorder & student-no.
    expect((await ask(b, 'POST', '/courses/$newCid/members/reorder', '', {'user_id': aliceId, 'after_user_id': null})).$1, 200);
    expect((await ask(b, 'PATCH', '/courses/$newCid/members/$aliceId/student-no', '', {'student_no': 'B113999'})).$1, 200);

    // Saved roster list & match confirm-numbers.
    expect(
      (await ask(b, 'PUT', '/courses/$newCid/roster-list', '', {
        'rows': [
          {'student_no': 'B113999', 'name': 'Alice', 'group': 'Team A'},
        ],
      })).$1,
      204,
    );
    expect(((await ask(b, 'GET', '/courses/$newCid/roster-list')).$2 as Map)['saved'], isTrue);
    final (sMatch, matchBody) = await ask(b, 'POST', '/courses/$newCid/roster-imports', '', {'saved': true});
    expect(sMatch, 201);
    final matchPreview = ImportPreview.fromJson(matchBody as Map<String, dynamic>);
    expect(matchPreview.isMatch, isTrue);
    expect((await ask(b, 'POST', '/roster-imports/${matchPreview.importId}/confirm-numbers', '', {'user_ids': <String>[]})).$1, 200);
    expect((await ask(b, 'DELETE', '/courses/$newCid/roster-list')).$1, 204);

    // Freeze blocks non-auditing add/remove, unfreeze allows.
    final freeze = FreezeState.fromJson((await ask(b, 'POST', '/courses/$newCid/roster-freeze')).$2 as Map<String, dynamic>);
    expect(freeze.frozen, isNotNull);
    expect((await ask(b, 'DELETE', '/courses/$newCid/members/$aliceId')).$1, 409);
    expect(FreezeState.fromJson((await ask(b, 'DELETE', '/courses/$newCid/roster-freeze')).$2 as Map<String, dynamic>).frozen, isNull);
    expect((await ask(b, 'PATCH', '/courses/$newCid/members/$aliceId', '', {'auditing': true})).$1, 200);
    expect((await ask(b, 'DELETE', '/courses/$newCid/members/$aliceId')).$1, 204);
  });

  /// The main course's students whose number is [no], by name.
  Future<Map<String, Member>> byName(DemoBackend b) async {
    final (_, body) = await ask(b, 'GET', '/courses/$cid/members', 'limit=100');
    return {for (final m in (body as Map)['results'] as List) Member.fromJson(m as Map<String, dynamic>).displayName: Member.fromJson(m)};
  }

  Future<int> conflicts(DemoBackend b) async => ((await ask(b, 'GET', '/courses/$cid/members')).$2 as Map)['student_no_conflicts'] as int;

  Future<(int, dynamic)> setNo(DemoBackend b, Member m, [Map<String, dynamic> body = const {}]) =>
      ask(b, 'PATCH', '/courses/$cid/members/${m.userId}/student-no', '', body);

  test('student numbers: the main course starts with one conflict and one typed-in number, in both languages', () async {
    for (final english in [false, true]) {
      final b = DemoBackend(english: english);
      final all = (await byName(b)).values;
      final conflict = [
        for (final m in all)
          if (m.isConflict) m,
      ];
      expect(conflict.map((m) => m.studentNo).toSet(), hasLength(1));
      expect(conflict.map((m) => m.joinedVia), unorderedEquals(['import', 'join_code']));
      expect(all.where((m) => m.isClaimed), hasLength(1));
      expect(await conflicts(b), 2);
      // Not the demo's own student, who keeps a confirmed number.
      expect(conflict.map((m) => m.userId), isNot(contains(b.world.roster.first['user_id'])));
    }
  });

  test('student numbers: confirming one side clears the other; changing or removing one side settles the other', () async {
    Future<(DemoBackend, Member, Member)> pair() async {
      final b = DemoBackend();
      final all = (await byName(b)).values.where((m) => m.isConflict).toList();
      return (b, all.firstWhere((m) => m.joinedVia == 'import'), all.firstWhere((m) => m.joinedVia == 'join_code'));
    }

    Future<Member> read(DemoBackend b, Member m) async => (await byName(b))[m.displayName]!;

    var (b, listed, typed) = await pair();
    expect((await setNo(b, listed)).$1, 200);
    expect((await read(b, listed)).studentNoState, 'confirmed');
    expect((await read(b, typed)).studentNo, isNull);
    expect(await conflicts(b), 0);
    // The one who lost it can be given their own, but not a number somebody holds, whatever its case.
    final claimed = (await byName(b)).values.firstWhere((m) => m.isClaimed);
    expect((await setNo(b, typed, {'student_no': claimed.studentNo})).$1, 400);
    expect((await setNo(b, typed, {'student_no': 'AB1'})).$1, 200);
    expect((await setNo(b, listed, {'student_no': 'ab1'})).$1, 400);
    expect((await ask(b, 'POST', '/courses/$cid/members', '', {'email': 'x@stu.demo.edu.tw', 'student_no': 'Ab1'})).$1, 400);

    // Change the typed side: the listed one is left alone with a number from the roster.
    (b, listed, typed) = await pair();
    expect((await setNo(b, typed, {'student_no': 'Z1'})).$1, 200);
    expect((await read(b, listed)).studentNoState, 'confirmed');

    // Clear the listed side: the typed one is left alone with a claim.
    (b, listed, typed) = await pair();
    expect((await setNo(b, listed, {'student_no': null})).$1, 200);
    expect((await read(b, typed)).studentNoState, 'claimed');

    (b, listed, typed) = await pair();
    expect((await ask(b, 'DELETE', '/courses/$cid/members/${listed.userId}')).$1, 204);
    expect((await read(b, typed)).studentNoState, 'claimed');
    expect(await conflicts(b), 0);
  });

  test('student numbers: the sample import meets the typed-in number; committing marks both as a conflict', () async {
    final b = DemoBackend();
    final claimed = (await byName(b)).values.firstWhere((m) => m.isClaimed);
    final (status, body) = await ask(b, 'POST', '/courses/$cid/roster-imports', '', {'csv': 'dummy'});
    expect(status, 201);
    final preview = ImportPreview.fromJson(body as Map<String, dynamic>);
    expect(preview.claimConflicts, 1);
    final row = preview.rows.singleWhere((r) => r.claimedBy != null);
    expect(row.claimedBy, claimed.displayName);
    expect(row.studentNo, claimed.studentNo);
    expect((await ask(b, 'POST', '/roster-imports/${preview.importId}/commit')).$1, 200);
    final after = (await byName(b)).values.where((m) => m.studentNo == claimed.studentNo).toList();
    expect(after, hasLength(2));
    expect(after.every((m) => m.isConflict), isTrue);
    expect(await conflicts(b), 4);
  });

  test('student numbers: a preview compares without case and refuses a confirmed or repeated number', () async {
    final b = DemoBackend();
    final all = (await byName(b)).values;
    final confirmed = all.firstWhere((m) => m.studentNoState == 'confirmed' && m.displayName != '');
    final (_, body) = await ask(b, 'POST', '/courses/$cid/roster-imports', '', {
      'rows': [
        {'account': 'new1@stu.demo.edu.tw', 'name': 'A', 'student_no': confirmed.studentNo},
        {'account': 'new2@stu.demo.edu.tw', 'name': 'B', 'student_no': 'q7'},
        {'account': 'new3@stu.demo.edu.tw', 'name': 'C', 'student_no': 'Q7'},
      ],
    });
    final preview = ImportPreview.fromJson(body as Map<String, dynamic>);
    expect(preview.rows.map((r) => r.status), ['error', 'new_account', 'error']);
    expect(preview.claimConflicts, 0);
  });

  test("student numbers: a new row with the number on a member's own row of the file is refused", () async {
    final b = DemoBackend();
    final claimed = (await byName(b)).values.firstWhere((m) => m.isClaimed);
    final (_, body) = await ask(b, 'POST', '/courses/$cid/roster-imports', '', {
      'rows': [
        {'account': 'new1@stu.demo.edu.tw', 'name': 'A', 'student_no': claimed.studentNo},
        {'account': claimed.email, 'name': claimed.displayName, 'student_no': claimed.studentNo},
      ],
    });
    final preview = ImportPreview.fromJson(body as Map<String, dynamic>);
    expect(preview.rows.map((r) => r.status), ['error', 'already_member']);
    expect(preview.claimConflicts, 0);
  });

  test("student numbers: every page and export shows the roster's number of today", () async {
    final b = DemoBackend();
    final typed = (await byName(b)).values.firstWhere((m) => m.isConflict && m.joinedVia == 'join_code');
    final (_, work) = await ask(b, 'GET', '/courses/$cid/assignments');
    final homework = ((work as Map)['results'] as List).first as Map;
    final (_, sheets) = await ask(b, 'GET', '/courses/$cid/attendance');
    final sheet = ((sheets as Map)['results'] as List).cast<Map<String, dynamic>>().firstWhere((s) => s['status'] == 'closed');
    final pages = [
      '/courses/$cid/stats/summary',
      '/courses/$cid/stats/students',
      '/courses/$cid/attendance/summary',
      '/attendance/${sheet['id']}/records',
      '/activities/${DemoBackend.examId}/exam-stats',
      '/assignments/${homework['id']}/submissions',
    ];

    Iterable<Object?> numbers(Object? v) sync* {
      if (v is List) yield* v.expand(numbers);
      if (v is! Map) return;
      if (v['user_id'] == typed.userId && v.containsKey('student_no')) yield v['student_no'];
      yield* v.values.expand(numbers);
    }

    Future<void> expectEverywhere(String? no) async {
      for (final path in pages) {
        final (status, body) = await ask(b, 'GET', path);
        expect(status, 200, reason: path);
        expect(numbers(body).toSet(), {no}, reason: path);
      }
      for (final path in ['/courses/$cid/attendance/export', '/exports/demo-export/download']) {
        final (status, body) = await ask(b, 'GET', path);
        expect(status, 200, reason: path);
        expect(utf8.decode((body as List).cast<int>()), contains('${no ?? ''},${typed.displayName},'), reason: path);
      }
    }

    await expectEverywhere(typed.studentNo);
    expect((await setNo(b, typed, {'student_no': 'Z9'})).$1, 200);
    await expectEverywhere('Z9');
    expect((await setNo(b, typed, {'student_no': null})).$1, 200);
    await expectEverywhere(null);
  });

  test('staff and groups: tas, teachers, create/auto/rename/members/delete per course', () async {
    final b = DemoBackend();
    final (_, created) = await ask(b, 'POST', '/courses', '', {'title': 'Group Course'});
    final newCid = (created as Map)['id'] as String;
    await ask(b, 'POST', '/courses/$newCid/roster-imports', '', {
      'csv': 'dummy',
    }).then((r) => ask(b, 'POST', '/roster-imports/${(r.$2 as Map)['import_id']}/commit'));

    // TA & teacher.
    final (sTa, taBody) = await ask(b, 'POST', '/courses/$newCid/tas', '', {'email': 'ta2@unicou.test'});
    expect(sTa, 201);
    final taId = ((taBody as Map)['ta'] as Map)['user_id'] as String;
    expect(((await ask(b, 'GET', '/courses/$newCid/tas')).$2 as Map)['results'], hasLength(1));

    // Promote TA to teacher, then remove teacher.
    final (sTea, teaBody) = await ask(b, 'POST', '/courses/$newCid/teachers', '', {'email': 'ta2@unicou.test'});
    expect(sTea, 201);
    expect((teaBody as Map)['promoted'], isTrue);
    expect((await ask(b, 'DELETE', '/courses/$newCid/teachers/$taId')).$1, 204);

    // Groups: auto, rename, members, delete one, delete all.
    final (sAuto, autoBody) = await ask(b, 'POST', '/courses/$newCid/groups/auto', '', {'group_count': 2});
    expect(sAuto, 200);
    final gv = GroupsView.fromJson(autoBody as Map<String, dynamic>);
    expect(gv.groups, hasLength(2));
    final g0 = gv.groups.first;
    final renamed = CourseGroup.fromJson((await ask(b, 'PATCH', '/groups/${g0.id}', '', {'name': 'Alpha'})).$2 as Map<String, dynamic>);
    expect(renamed.name, 'Alpha');

    final (sNewG, newGBody) = await ask(b, 'POST', '/courses/$newCid/groups', '', {
      'name': 'Beta',
      'user_ids': [g0.members.first.userId],
    });
    expect(sNewG, 201);
    final newG = CourseGroup.fromJson(newGBody as Map<String, dynamic>);
    expect(newG.members.single.userId, g0.members.first.userId);

    expect((await ask(b, 'PUT', '/groups/${newG.id}/members', '', {'user_ids': <String>[]})).$1, 200);
    expect((await ask(b, 'DELETE', '/groups/${newG.id}')).$1, 204);
    expect((await ask(b, 'DELETE', '/courses/$newCid/groups')).$1, 204);
    expect(GroupsView.fromJson((await ask(b, 'GET', '/courses/$newCid/groups')).$2 as Map<String, dynamic>).groups, isEmpty);
  });

  test('per-course state in DemoWorld: folders, announcements, discussions, messages, reports, alert settings, grade scheme', () async {
    final b = DemoBackend();
    final (_, created) = await ask(b, 'POST', '/courses', '', {'title': 'Second Course'});
    final c2 = (created as Map)['id'] as String;

    // Folders are isolated per course.
    expect((await ask(b, 'POST', '/courses/$c2/folders', '', {'name': 'Week 1'})).$1, 201);
    expect(((await ask(b, 'GET', '/courses/$c2/folders')).$2 as Map)['results'], hasLength(1));
    expect(
      (((await ask(b, 'GET', '/courses/$cid/folders')).$2 as Map)['results'] as List).any((f) => (f as Map)['name'] == 'Week 1'),
      isFalse,
    );

    // Announcements & discussions are isolated per course.
    expect((await ask(b, 'POST', '/courses/$c2/announcements', '', {'title': 'Hello C2', 'body': 'Body'})).$1, 201);
    expect(((await ask(b, 'GET', '/courses/$c2/announcements')).$2 as Map)['results'], hasLength(1));
    expect(
      (((await ask(b, 'GET', '/courses/$cid/announcements')).$2 as Map)['results'] as List).any((a) => (a as Map)['title'] == 'Hello C2'),
      isFalse,
    );

    final (_, discBody) = await ask(b, 'POST', '/courses/$c2/discussions', '', {'title': 'Topic C2', 'body': 'Text'});
    final tid = (discBody as Map)['id'] as String;
    expect((await ask(b, 'POST', '/discussions/$tid/replies', '', {'body': 'Reply 1'})).$1, 201);
    expect(((await ask(b, 'GET', '/courses/$c2/badges')).$2 as Map)['discussions'], 0, reason: 'what one wrote oneself is not new');
    expect((await ask(b, 'PUT', '/courses/$c2/discussions/seen')).$1, 200);
    expect(((await ask(b, 'GET', '/courses/$c2/badges')).$2 as Map)['discussions'], 0);

    // Messages per course.
    expect((await ask(b, 'POST', '/courses/$c2/messages/u1', '', {'body': 'Hi'})).$1, 201);
    expect(((await ask(b, 'GET', '/courses/$c2/messages')).$2 as Map)['threads'], hasLength(1));
    expect(((await ask(b, 'GET', '/courses/$cid/messages')).$2 as Map)['threads'], hasLength(2));

    // Alert settings & grade scheme per course.
    expect((await ask(b, 'PUT', '/courses/$c2/alert-settings', '', {'enabled': false})).$1, 200);
    expect(((await ask(b, 'GET', '/courses/$c2/alert-settings')).$2 as Map)['enabled'], isFalse);
    expect(((await ask(b, 'GET', '/courses/$cid/alert-settings')).$2 as Map)['enabled'], isTrue);

    expect(
      (await ask(b, 'PUT', '/courses/$c2/grade-scheme', '', {
        'weights': {'attendance': 100},
        'visible_to_students': false,
      })).$1,
      200,
    );
    expect(((await ask(b, 'GET', '/courses/$c2/grade-scheme')).$2 as Map)['visible_to_students'], isFalse);
    expect(((await ask(b, 'GET', '/courses/$cid/grade-scheme')).$2 as Map)['visible_to_students'], isTrue);
  });

  test('me: reports, blocks, friend requests (demo.friend4 auto-accepts after read), early-warning handoff', () async {
    final b = DemoBackend();

    // Report.
    expect((await ask(b, 'POST', '/reports', '', {'kind': 'reply', 'target_id': 'r1', 'course_id': cid, 'reason': 'spam'})).$1, 204);
    expect(((await ask(b, 'GET', '/courses/$cid/reports')).$2 as Map)['results'], hasLength(2));

    // Block removes friend.
    expect((await ask(b, 'POST', '/me/blocks', '', {'user_id': DemoWorld.friendId})).$1, 204);
    final fAfterBlock = FriendsState.fromJson((await ask(b, 'GET', '/me/friends')).$2 as Map<String, dynamic>);
    expect(fAfterBlock.friends.map((f) => f.userId), isNot(contains(DemoWorld.friendId)));

    // Friend request to demo.friend4: shows in outgoing once, then accepts on next read.
    final (sReq, reqBody) = await ask(b, 'POST', '/me/friends/requests', '', {'username': 'demo.friend4'});
    expect(sReq, 200);
    expect((reqBody as Map)['status'], 'pending');

    final f1 = FriendsState.fromJson((await ask(b, 'GET', '/me/friends')).$2 as Map<String, dynamic>);
    expect(f1.outgoing.map((f) => f.username), contains('demo.friend4'));
    final f2 = FriendsState.fromJson((await ask(b, 'GET', '/me/friends')).$2 as Map<String, dynamic>);
    expect(f2.outgoing, isEmpty);
    expect(f2.friends.map((f) => f.username), contains('demo.friend4'));
    final prof = PublicProfile.fromJson((await ask(b, 'GET', '/users/@demo.friend4')).$2 as Map<String, dynamic>);
    expect(prof.relationship, Relationship.friends);

    // Early warning handoff: 409 when none confirmed, 200 CSV after confirming one.
    expect((await ask(b, 'POST', '/courses/$cid/early-warning/handoff')).$1, 409);
    final ewStudentId =
        (((await ask(b, 'GET', '/courses/$cid/early-warning')).$2 as Map)['students'] as List).cast<Map<String, dynamic>>().first['user_id']
            as String;
    expect((await ask(b, 'PUT', '/courses/$cid/early-warning/$ewStudentId', '', {'decision': 'confirmed'})).$1, 200);
    final (sHand, handBytes) = await ask(b, 'POST', '/courses/$cid/early-warning/handoff');
    expect(sHand, 200);
    expect(utf8.decode(handBytes as List<int>), contains(ewStudentId.isNotEmpty ? '113' : ''));
  });
}
