import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/demo/demo_world.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/attendance/attendance_models.dart';
import 'package:unicou_app/features/attendance/attendance_repository.dart' show AttendanceCodeBatch;
import 'package:unicou_app/features/exam/exam_entry.dart';
import 'package:unicou_app/features/exam/exam_models.dart';
import 'package:unicou_app/features/exam/exam_monitor.dart' show MonitorView;
import 'package:unicou_app/features/live/draws.dart' show DrawResult;
import 'package:unicou_app/features/live/projector_cursor.dart';

void main() {
  const cid = DemoBackend.courseId;
  const otherCid = DemoWorld.otherId;
  const emptyCid = DemoWorld.nextId;

  /// A finished sheet of the main course's attendance list.
  const closedSheetId = '01a28bea-959a-70cd-9ee9-12fa02ea1147';

  Uri liveUri(String courseId) => Uri.parse('wss://demo.invalid/api/v1/courses/$courseId/live/ws');
  Future<(int, Object?)> ask(DemoBackend b, String method, String path, [String query = '', Object? data]) =>
      b.handle(method, path, query, data);
  Map<String, dynamic> mapOf(Object? body) => Map<String, dynamic>.from(body! as Map);
  List<Map<String, dynamic>> listOf(Object? v) => [for (final e in v! as List<dynamic>) Map<String, dynamic>.from(e as Map)];
  String? codeOf(Object? body) => ((body as Map?)?['error'] as Map?)?['code'] as String?;

  LiveState foldFrames(List<Map<String, dynamic>> frames) {
    var state = const LiveState();
    for (final f in frames) {
      state = reduceLive(state, LiveEnvelope.fromJson(f));
    }
    return state;
  }

  test('live snapshots are scoped per course and zero-student courses do not crash', () {
    fakeAsync((async) {
      final b = DemoBackend(random: Random(7));
      final mainFrames = <Map<String, dynamic>>[];
      final otherFrames = <Map<String, dynamic>>[];
      final cMain = b.connect(liveUri(cid), const []);
      final cOther = b.connect(liveUri(otherCid), const []);
      final sMain = cMain.stream.listen((f) => mainFrames.add(jsonDecode(f! as String) as Map<String, dynamic>));
      final sOther = cOther.stream.listen((f) => otherFrames.add(jsonDecode(f! as String) as Map<String, dynamic>));

      cMain.send(jsonEncode({'type': 'hello'}));
      cOther.send(jsonEncode({'type': 'hello'}));
      async.flushMicrotasks();

      final mainState = foldFrames(mainFrames);
      final otherState = foldFrames(otherFrames);
      expect(mainState.synced, isTrue);
      expect(mainState.qa.questions, isNotEmpty);
      expect(otherState.synced, isTrue);
      expect(otherState.qa.questions, isEmpty);
      expect(otherState.feedback.open, isFalse);

      // The chart by minute of the class that is on ends with the very shares shown above it.
      final on = mainState.feedback;
      expect(on.responders, greaterThan(0));
      expect(on.trend.last.counts, on.counts);
      expect(on.trend.length, greaterThan(1));
      expect(otherState.pulse.results, isEmpty);

      // Zero-student course: attendance, question and draw all behave cleanly without crashing.
      late (int, Object?) attRes;
      unawaited(ask(b, 'POST', '/courses/$emptyCid/attendance', '', {'mode': 'quick'}).then((r) => attRes = r));
      async.flushMicrotasks();
      expect(attRes.$1, 201);
      final sheet = AttendanceSheet.fromJson(mapOf(attRes.$2));
      async.elapse(const Duration(seconds: 5));
      unawaited(ask(b, 'POST', '/attendance/${sheet.id}/close'));
      async.elapse(const Duration(seconds: 2));

      late (int, Object?) summaryRes;
      unawaited(ask(b, 'GET', '/courses/$emptyCid/attendance/summary').then((r) => summaryRes = r));
      async.flushMicrotasks();
      expect(mapOf(summaryRes.$2)['closed_sessions'], 1);
      expect(listOf(mapOf(summaryRes.$2)['results']), isEmpty);

      late (int, Object?) drawRes;
      unawaited(ask(b, 'POST', '/courses/$emptyCid/draws', '', {'scope': 'all', 'count': 1}).then((r) => drawRes = r));
      async.flushMicrotasks();
      expect((drawRes.$1, codeOf(drawRes.$2)), (409, 'draw.errEmptyPool'));

      unawaited(sMain.cancel());
      unawaited(sOther.cancel());
      unawaited(cMain.close());
      unawaited(cOther.close());
    });
  });

  test('attendance: the table agrees with the sheets, the summary and the file; the rest on time and back', () async {
    final b = DemoBackend(random: Random(3));
    Future<Map<String, dynamic>> read(String path) async {
      final (status, body) = await ask(b, 'GET', path);
      expect(status, 200, reason: path);
      return mapOf(body);
    }

    Future<AttendanceMatrix> table() async => AttendanceMatrix.fromJson(await read('/courses/$cid/attendance/matrix'));
    final before = await table();
    expect(before.sheets.length, greaterThan(1));
    expect(before.students, isNotEmpty);
    final opened = [for (final s in before.sheets) s.openedAt!];
    expect(opened, [...opened]..sort());
    expect(before.students.every((s) => s.marks.length == before.sheets.length), isTrue);
    final summary = {
      for (final r in listOf((await read('/courses/$cid/attendance/summary'))['results'])) r['user_id']: SummaryRow.fromJson(r),
    };
    for (final s in before.students) {
      expect(s.marks.where((m) => m == 'absent').length, summary[s.who.userId]!.absent);
    }

    Future<Map<String, dynamic>> listed() async =>
        listOf((await read('/courses/$cid/attendance'))['results']).singleWhere((s) => s['id'] == closedSheetId);
    final counts = AttendanceSheet.fromJson(await listed()).counts!;
    final column = before.sheets.indexWhere((s) => s.id == closedSheetId);
    expect(counts.absent, before.students.where((s) => s.marks[column] == 'absent').length);
    expect(counts.absent, greaterThan(0));

    final (status, marked) = await ask(b, 'POST', '/attendance/$closedSheetId/records:bulk', '', {'status': 'on_time'});
    expect(status, 200);
    final changed = listOf(mapOf(marked)['changed']);
    expect(changed, hasLength(counts.absent));
    expect((await table()).students.where((s) => s.marks[column] == 'absent'), isEmpty);
    final (_, again) = await ask(b, 'POST', '/attendance/$closedSheetId/records:bulk', '', {'status': 'on_time'});
    expect(mapOf(again)['changed'], isEmpty);
    // No check-in is made up on a sheet that students checked in to.
    final rows = listOf((await read('/attendance/$closedSheetId/records'))['results']);
    expect(rows.singleWhere((r) => r['user_id'] == changed.first['user_id'])['checked_in_at'], isNull);

    // One of them is changed again: it stays.
    final kept = changed.first;
    await ask(b, 'PATCH', '/attendance/$closedSheetId/records/${kept['user_id']}', '', {'rev': kept['rev'], 'status': 'late'});
    final (_, undone) = await ask(b, 'POST', '/attendance/$closedSheetId/records:bulk-undo', '', {'records': changed});
    expect(mapOf(undone)['reverted'], changed.length - 1);
    expect((await table()).students.singleWhere((s) => s.who.userId == kept['user_id']).marks[column], 'late');
    expect(AttendanceSheet.fromJson(await listed()).counts!.absent, counts.absent - 1);

    // Somebody who was not in the class then: a dash in the table, words in the file.
    await ask(b, 'POST', '/courses/$otherCid/attendance', '', {'mode': 'quick'});
    final running = AttendanceMatrix.fromJson(await read('/courses/$otherCid/attendance/matrix'));
    expect(running.inProgress, isTrue);
    final (_, file) = await ask(b, 'GET', '/courses/$cid/attendance/export');
    final lines = const LineSplitter().convert(utf8.decode((file! as List).cast<int>().skip(3).toList()));
    final head = lines.indexWhere((l) => l.startsWith('座號,學號,姓名,Email,'));
    expect(head, before.inProgress ? 1 : 0);
    expect(lines[head], endsWith(',準時,遲到,未到,請假,出席率（%）'));
    for (final (i, s) in (await table()).students.indexed) {
      final rate = s.who.attendanceRate!;
      expect(rate, closeTo((s.who.onTime + s.who.late) / s.marks.nonNulls.length, 0.0001));
      expect(double.parse(lines[head + 1 + i].split(',').last), closeTo(rate * 100, 0.001));
    }
    expect(lines.length - head - 1, before.students.length);
  });

  test('attendance: gps check-in with rotating code, locations, auto-close, overrides on recorded sheets, summary and schedules', () {
    fakeAsync((async) {
      final t0 = DateTime.utc(2027, 4, 1, 2, 0);
      final b = DemoBackend(random: Random(11), clock: () => t0.add(async.elapsed));
      final frames = <Map<String, dynamic>>[];
      final conn = b.connect(liveUri(otherCid), const []);
      final sub = conn.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));
      conn.send(jsonEncode({'type': 'hello'}));
      async.flushMicrotasks();

      // Create GPS sheet with rotating code and short 2-minute window.
      late (int, Object?) created;
      unawaited(
        ask(b, 'POST', '/courses/$otherCid/attendance', '', {
          'mode': 'gps',
          'on_time_min': 1,
          'late_min': 1,
          'code_required': true,
          'radius_m': 120,
          'center': {'lat': 25.033, 'lng': 121.565, 'accuracy_m': 10},
        }).then((r) => created = r),
      );
      async.flushMicrotasks();
      expect(created.$1, 201);
      final sheet = AttendanceSheet.fromJson(mapOf(created.$2));
      expect(sheet.mode, 'gps');
      expect(sheet.status, 'open');

      // Second open sheet in the same course is refused.
      late (int, Object?) second;
      unawaited(ask(b, 'POST', '/courses/$otherCid/attendance', '', {'mode': 'quick'}).then((r) => second = r));
      async.flushMicrotasks();
      expect((second.$1, codeOf(second.$2)), (409, 'attendance.errAnotherOpen'));

      // show_on_home can be patched while open; title cannot; deleting an open sheet is refused.
      late (int, Object?) homePatch;
      late (int, Object?) titlePatch;
      late (int, Object?) delOpen;
      unawaited(ask(b, 'PATCH', '/attendance/${sheet.id}', '', {'show_on_home': false}).then((r) => homePatch = r));
      unawaited(ask(b, 'PATCH', '/attendance/${sheet.id}', '', {'title': 'Nope'}).then((r) => titlePatch = r));
      unawaited(ask(b, 'DELETE', '/attendance/${sheet.id}').then((r) => delOpen = r));
      async.flushMicrotasks();
      expect(AttendanceSheet.fromJson(mapOf(homePatch.$2)).showOnHome, isFalse);
      expect((titlePatch.$1, codeOf(titlePatch.$2)), (409, 'attendance.errNotEditable'));
      expect((delOpen.$1, codeOf(delOpen.$2)), (409, 'attendance.errSettling'));

      // Rotating code validation & GPS check-in.
      late (int, Object?) codeRes;
      unawaited(ask(b, 'GET', '/attendance/${sheet.id}/code').then((r) => codeRes = r));
      async.flushMicrotasks();
      final nowMs = DateTime.utc(2027, 4, 1, 2, 0).millisecondsSinceEpoch;
      final batch = AttendanceCodeBatch.fromJson(mapOf(codeRes.$2), sentAt: nowMs, receivedAt: nowMs);
      final currentCode = batch.slots.first.code;

      late (int, Object?) badCode;
      late (int, Object?) noLoc;
      late (int, Object?) goodCheckIn;
      unawaited(ask(b, 'POST', '/attendance/${sheet.id}/check-in', '', {'code': '000000'}).then((r) => badCode = r));
      unawaited(ask(b, 'POST', '/attendance/${sheet.id}/check-in', '', {'code': currentCode}).then((r) => noLoc = r));
      unawaited(
        ask(b, 'POST', '/attendance/${sheet.id}/check-in', '', {
          'code': currentCode,
          'lat': 25.0331,
          'lng': 121.5651,
          'accuracy_m': 15,
        }).then((r) => goodCheckIn = r),
      );
      async.flushMicrotasks();
      expect((badCode.$1, codeOf(badCode.$2)), (400, 'attendance.errCodeInvalid'));
      expect((noLoc.$1, codeOf(noLoc.$2)), (400, 'attendance.errLocationRequired'));
      final checkIn = CheckInResult.fromJson(mapOf(goodCheckIn.$2));
      expect(checkIn.status, 'on_time');
      expect(checkIn.gpsFlag, 'none');

      // Simulated GPS pins & auto-close at closes_at (2 minutes).
      async.elapse(const Duration(seconds: 10));
      late (int, Object?) locRes;
      unawaited(ask(b, 'GET', '/attendance/${sheet.id}/locations').then((r) => locRes = r));
      async.flushMicrotasks();
      final locations = SheetLocations.fromJson(mapOf(locRes.$2));
      expect(locations.hasCenter, isTrue);
      expect(locations.pins, isNotEmpty);

      async.elapse(const Duration(minutes: 2, seconds: 5));
      expect(
        frames.map((f) => f['type']),
        containsAll(['attendance.opened', 'attendance.updated', 'attendance.closed', 'attendance.settled']),
      );
      final state = foldFrames(frames);
      expect(state.attendance, isEmpty);

      late (int, Object?) afterGet;
      unawaited(ask(b, 'GET', '/attendance/${sheet.id}').then((r) => afterGet = r));
      async.flushMicrotasks();
      expect(AttendanceSheet.fromJson(mapOf(afterGet.$2)).status, 'closed');

      // Closed sheet can be deleted and disappears from list & detail.
      late (int, Object?) delClosed;
      late (int, Object?) afterDel;
      unawaited(ask(b, 'DELETE', '/attendance/${sheet.id}').then((r) => delClosed = r));
      unawaited(ask(b, 'GET', '/attendance/${sheet.id}').then((r) => afterDel = r));
      async.flushMicrotasks();
      expect(delClosed.$1, 204);
      expect(afterDel.$1, 404);

      // Overrides on the recorded closed sheet update records, summary and student attendance history.
      late (int, Object?) recRes;
      unawaited(ask(b, 'GET', '/attendance/$closedSheetId/records').then((r) => recRes = r));
      async.flushMicrotasks();
      final recRows = [for (final r in listOf(mapOf(recRes.$2)['results'])) AttendanceRecord.fromJson(r)];
      final target = recRows.first;

      late (int, Object?) sumBefore;
      unawaited(ask(b, 'GET', '/courses/$cid/attendance/summary').then((r) => sumBefore = r));
      async.flushMicrotasks();
      final beforeRow = [for (final r in listOf(mapOf(sumBefore.$2)['results'])) SummaryRow.fromJson(r)]
          .singleWhere((r) => r.userId == target.userId);

      late (int, Object?) patched;
      late (int, Object?) conflict;
      unawaited(
        ask(b, 'PATCH', '/attendance/$closedSheetId/records/${target.userId}', '', {
          'rev': target.rev,
          'status': 'leave',
          'leave_type': 'sick',
        }).then((r) => patched = r),
      );
      unawaited(
        ask(b, 'PATCH', '/attendance/$closedSheetId/records/${target.userId}', '', {
          'rev': target.rev,
          'status': 'absent',
        }).then((r) => conflict = r),
      );
      async.flushMicrotasks();
      expect(patched.$1, 200);
      expect(conflict.$1, 409);

      late (int, Object?) sumAfter;
      unawaited(ask(b, 'GET', '/courses/$cid/attendance/summary').then((r) => sumAfter = r));
      async.flushMicrotasks();
      final afterRow = [for (final r in listOf(mapOf(sumAfter.$2)['results'])) SummaryRow.fromJson(r)]
          .singleWhere((r) => r.userId == target.userId);
      expect(afterRow.leave, beforeRow.leave + 1);

      // Schedules on another course create upcoming sheets, patch auto_open, and delete cancels them.
      late (int, Object?) schedRes;
      unawaited(
        ask(b, 'POST', '/courses/$otherCid/attendance-schedules', '', {
          'mode': 'quick',
          'start_date': '2027-04-05',
          'end_date': '2027-04-20',
          'weekdays': [1, 3],
          'time_of_day': '10:00',
          'on_time_min': 3,
          'late_min': 5,
        }).then((r) => schedRes = r),
      );
      async.flushMicrotasks();
      expect(schedRes.$1, 201);
      final sched = AttendanceSchedule.fromJson(mapOf(schedRes.$2));
      expect(sched.createdSessions, greaterThan(0));

      late (int, Object?) upcomingRes;
      late (int, Object?) patchSched;
      late (int, Object?) delSched;
      unawaited(ask(b, 'GET', '/courses/$otherCid/attendance', 'view=upcoming').then((r) => upcomingRes = r));
      unawaited(ask(b, 'PATCH', '/attendance-schedules/${sched.id}', '', {'auto_open': true}).then((r) => patchSched = r));
      unawaited(ask(b, 'DELETE', '/attendance-schedules/${sched.id}').then((r) => delSched = r));
      async.flushMicrotasks();
      expect(listOf(mapOf(upcomingRes.$2)['results']), hasLength(sched.createdSessions!));
      expect(AttendanceSchedule.fromJson(mapOf(patchSched.$2)).autoOpen, isTrue);
      expect(mapOf(delSched.$2)['cancelled'], sched.createdSessions);

      unawaited(sub.cancel());
      unawaited(conn.close());
    });
  });

  test('attendance: a scheduled sheet started by hand, versions on the events, and a location to review', () {
    fakeAsync((async) {
      final t0 = DateTime.utc(2027, 4, 1, 0, 0);
      final b = DemoBackend(random: Random(11), clock: () => t0.add(async.elapsed));
      final frames = <Map<String, dynamic>>[];
      final conn = b.connect(liveUri(otherCid), const []);
      final sub = conn.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));
      conn.send(jsonEncode({'type': 'hello'}));
      (int, Object?) run(String method, String path, [String query = '', Object? data]) {
        late (int, Object?) answer;
        unawaited(ask(b, method, path, query, data).then((r) => answer = r));
        async.flushMicrotasks();
        return answer;
      }

      final made = run('POST', '/courses/$otherCid/attendance-schedules', '', {
        'mode': 'gps',
        'start_date': '2027-04-02',
        'end_date': '2027-04-30',
        'weekdays': [1, 2, 3, 4, 5],
        'time_of_day': '08:10',
        'timezone': 'Asia/Taipei',
        'on_time_min': 3,
        'late_min': 5,
        'center': {'lat': 25.033, 'lng': 121.565, 'accuracy_m': 10},
      });
      expect(made.$1, 201);
      final sheet = AttendanceSheet.fromJson(
        listOf(mapOf(run('GET', '/courses/$otherCid/attendance', 'view=upcoming').$2)['results']).first,
      );
      expect(AttendanceSheet.fromJson(mapOf(run('GET', '/attendance/${sheet.id}').$2)).status, 'scheduled');
      final opened = run('POST', '/attendance/${sheet.id}/open', '', const <String, Object?>{});
      expect((opened.$1, AttendanceSheet.fromJson(mapOf(opened.$2)).status), (200, 'open'));

      async.elapse(const Duration(minutes: 2));
      final page = mapOf(run('GET', '/attendance/${sheet.id}/records').$2);
      final rows = [for (final r in listOf(page['results'])) AttendanceRecord.fromJson(r)];
      final state = foldFrames(frames);
      final changes = state.attendanceChanges[sheet.id]!;
      expect(changes, isNotEmpty);
      for (final r in rows) {
        if (changes[r.userId] case final c?) expect((c.rev, c.status, c.details['checked_in_at']), (r.rev, r.status, r.checkedInAt));
      }
      final flagged = rows.where((r) => r.suspicious).toList();
      expect(flagged.single.reviewReasons, ['out_of_range']);
      expect(state.attendance[sheet.id]!.counts!['needs_review'], 1);

      // Confirmed: nothing left to review, in the answer's row, the list and the counts.
      final path = '/attendance/${sheet.id}/records/${flagged.single.userId}';
      final confirmed = mapOf(run('PATCH', path, '', {'rev': flagged.single.rev, 'gps_flag': 'confirmed'}).$2);
      expect(flagged.single.merge(confirmed).suspicious, isFalse);
      final again = mapOf(run('GET', '/attendance/${sheet.id}/records').$2);
      expect([for (final r in listOf(again['results'])) AttendanceRecord.fromJson(r)].where((r) => r.suspicious), isEmpty);
      expect((again['counts'] as Map)['needs_review'], 0);
      unawaited(sub.cancel());
    });
  });

  test('student attendance history reflects newly closed sheets', () {
    fakeAsync((async) {
      final b = DemoBackend(student: true, random: Random(3));
      late (int, Object?) before;
      unawaited(ask(b, 'GET', '/courses/$cid/me/attendance').then((r) => before = r));
      async.flushMicrotasks();
      final myBefore = MyAttendance.fromJson(mapOf(before.$2));
      expect(myBefore.closedSessions, greaterThan(0));

      late (int, Object?) made;
      unawaited(ask(b, 'POST', '/courses/$cid/attendance', '', {'mode': 'quick', 'code_required': false}).then((r) => made = r));
      async.flushMicrotasks();
      expect(made.$1, 201);
      final sheetId = mapOf(made.$2)['id'] as String;
      late (int, Object?) ciRes;
      unawaited(ask(b, 'POST', '/attendance/$sheetId/check-in', '', const <String, dynamic>{}).then((r) => ciRes = r));
      unawaited(ask(b, 'POST', '/attendance/$sheetId/close'));
      async.elapse(const Duration(seconds: 2));
      expect(ciRes.$1, 200);

      late (int, Object?) after;
      unawaited(ask(b, 'GET', '/courses/$cid/me/attendance').then((r) => after = r));
      async.flushMicrotasks();
      final myAfter = MyAttendance.fromJson(mapOf(after.$2));
      expect(myAfter.closedSessions, myBefore.closedSessions + 1);
      expect(myAfter.onTime, myBefore.onTime + 1);
    });
  });

  test('activities: create, edit with rev, duplicate, quick live key, schedule auto-open, reset, keep-images and misconceptions', () {
    fakeAsync((async) {
      final t0 = DateTime.utc(2027, 4, 1, 3, 0);
      final b = DemoBackend(random: Random(19), clock: () => t0.add(async.elapsed));
      final frames = <Map<String, dynamic>>[];
      final conn = b.connect(liveUri(otherCid), const []);
      final sub = conn.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));

      // Create with folder_id and tags, then read back from list and detail.
      late (int, Object?) made;
      unawaited(
        ask(b, 'POST', '/courses/$otherCid/activities', '', {
          'kind': 'question',
          'title': 'Capital check',
          'folder_id': 'folder-w1',
          'tags': ['week1', 'review'],
          'status': 'ready',
          'items': [
            {
              'type': 'single',
              'prompt': 'Pick A',
              'options': [
                {'label': 'A', 'is_correct': true},
                {'label': 'B', 'is_correct': false},
              ],
            },
          ],
        }).then((r) => made = r),
      );
      async.flushMicrotasks();
      expect(made.$1, 201);
      final created = Activity.fromJson(mapOf(made.$2));
      expect(created.folderId, 'folder-w1');
      expect(created.tags, ['week1', 'review']);

      // Edit with rev & reject stale rev.
      late (int, Object?) edited;
      late (int, Object?) stale;
      unawaited(ask(b, 'PUT', '/activities/${created.id}', '', {'rev': created.rev, 'title': 'Renamed'}).then((r) => edited = r));
      unawaited(ask(b, 'PUT', '/activities/${created.id}', '', {'rev': created.rev, 'title': 'Stale'}).then((r) => stale = r));
      async.flushMicrotasks();
      final updated = Activity.fromJson(mapOf(edited.$2));
      expect(updated.title, 'Renamed');
      expect(updated.rev, created.rev + 1);
      expect(stale.$1, 409);

      // Misconceptions persist and bump rev.
      final wrongOptId = updated.items.first.options[1].id!;
      late (int, Object?) miscRes;
      unawaited(
        ask(b, 'PUT', '/activities/${created.id}/misconceptions', '', {
          'rev': updated.rev,
          'options': [
            {'option_id': wrongOptId, 'misconception': 'Confused B with A'},
          ],
        }).then((r) => miscRes = r),
      );
      async.flushMicrotasks();
      expect(Activity.fromJson(mapOf(miscRes.$2)).items.first.options[1].misconception, 'Confused B with A');

      // Duplicate & delete duplicate.
      late (int, Object?) dupRes;
      unawaited(ask(b, 'POST', '/activities/${created.id}/duplicate').then((r) => dupRes = r));
      async.flushMicrotasks();
      expect(dupRes.$1, 201);
      final dup = Activity.fromJson(mapOf(dupRes.$2));
      expect(dup.id, isNot(created.id));
      expect(dup.tags, ['week1', 'review']);
      late (int, Object?) delDup;
      unawaited(ask(b, 'DELETE', '/activities/${dup.id}').then((r) => delDup = r));
      async.flushMicrotasks();
      expect(delDup.$1, 204);

      // Schedule auto-opens at open_at and closes at close_at.
      final openAt = t0.millisecondsSinceEpoch + 5000;
      final closeAt = t0.millisecondsSinceEpoch + 35000;
      late (int, Object?) schRes;
      unawaited(ask(b, 'PUT', '/activities/${created.id}/schedule', '', {'open_at': openAt, 'close_at': closeAt}).then((r) => schRes = r));
      async.flushMicrotasks();
      expect(schRes.$1, 200);
      expect(mapOf(schRes.$2)['status'], 'scheduled');
      async.elapse(const Duration(seconds: 6));
      late (int, Object?) whileOpen;
      unawaited(ask(b, 'GET', '/activities/${created.id}').then((r) => whileOpen = r));
      async.flushMicrotasks();
      expect(Activity.fromJson(mapOf(whileOpen.$2)).status, 'open');

      // Opening an already open question is refused.
      late (int, Object?) reopenErr;
      unawaited(ask(b, 'POST', '/activities/${created.id}/open', '', const <String, dynamic>{}).then((r) => reopenErr = r));
      async.flushMicrotasks();
      expect((reopenErr.$1, codeOf(reopenErr.$2)), (409, 'live.errNotOpenable'));

      // Close, then reset to run 2, and review run 1.
      async.elapse(const Duration(seconds: 35));
      late (int, Object?) resetRes;
      unawaited(ask(b, 'POST', '/activities/${created.id}/reset').then((r) => resetRes = r));
      async.flushMicrotasks();
      expect(Activity.fromJson(mapOf(resetRes.$2)).runNo, 2);
      late (int, Object?) reviewRun1;
      unawaited(ask(b, 'GET', '/activities/${created.id}/review', 'run_no=1').then((r) => reviewRun1 = r));
      async.flushMicrotasks();
      final rev1 = ActivityReview.fromJson(mapOf(reviewRun1.$2));
      expect(rev1.runNo, 1);
      expect(rev1.currentRunNo, 2);
      expect(rev1.respondentCount, greaterThan(0));

      // Quick question: opens immediately, PATCH /live mutates correct key & extends, auto-closes at ends_at.
      late (int, Object?) quickRes;
      unawaited(ask(b, 'POST', '/courses/$otherCid/quick', '', {'type': 'single', 'duration_sec': 30}).then((r) => quickRes = r));
      async.flushMicrotasks();
      expect(quickRes.$1, 201);
      final quick = Activity.fromJson(mapOf(quickRes.$2));
      async.elapse(const Duration(seconds: 5));
      late (int, Object?) livePatch;
      unawaited(
        ask(b, 'PATCH', '/activities/${quick.id}/live', '', {
          'correct': ['B'],
          'revealed': true,
          'extend_sec': 30,
        }).then((r) => livePatch = r),
      );
      async.flushMicrotasks();
      expect(livePatch.$1, 200);
      late (int, Object?) quickDetail;
      unawaited(ask(b, 'GET', '/activities/${quick.id}').then((r) => quickDetail = r));
      async.flushMicrotasks();
      final qAfter = Activity.fromJson(mapOf(quickDetail.$2));
      expect(qAfter.revealed, isTrue);
      expect(qAfter.items.first.options.singleWhere((o) => o.label == 'B').isCorrect, isTrue);
      expect(qAfter.items.first.options.singleWhere((o) => o.label == 'A').isCorrect, isFalse);

      // Keep-images on a closed image activity works once, then hits live.errImagesKeepMax.
      late (int, Object?) imgMade;
      unawaited(
        ask(b, 'POST', '/courses/$otherCid/activities', '', {
          'kind': 'question',
          'title': 'Photo',
          'items': [
            {'type': 'image', 'prompt': 'Upload sketch'},
          ],
        }).then((r) => imgMade = r),
      );
      async.flushMicrotasks();
      final imgId = mapOf(imgMade.$2)['id'] as String;
      unawaited(ask(b, 'POST', '/activities/$imgId/open', '', {'duration_sec': 10}));
      async.elapse(const Duration(seconds: 12));
      late (int, Object?) keep1;
      late (int, Object?) keep2;
      unawaited(ask(b, 'POST', '/activities/$imgId/keep-images').then((r) => keep1 = r));
      unawaited(ask(b, 'POST', '/activities/$imgId/keep-images').then((r) => keep2 = r));
      async.flushMicrotasks();
      expect(keep1.$1, 200);
      expect((keep2.$1, codeOf(keep2.$2)), (409, 'live.errImagesKeepMax'));

      // Finish all timers cleanly.
      async.elapse(const Duration(minutes: 2));
      expect(frames.map((f) => f['type']), containsAll(['activity.opened', 'activity.updated', 'activity.closed', 'activity.settled']));

      unawaited(sub.cancel());
      unawaited(conn.close());
    });
  });

  test('all question types produce valid stats and reducer state, and numeric preview evaluates formulas', () {
    fakeAsync((async) {
      final b = DemoBackend(random: Random(23));
      final frames = <Map<String, dynamic>>[];
      final conn = b.connect(liveUri(otherCid), const []);
      final sub = conn.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));

      // Numeric preview.
      late (int, Object?) previewRes;
      unawaited(
        ask(b, 'POST', '/courses/$otherCid/numeric-preview', '', {
          'prompt': 'Compute {{a}} + {{b}} * 2',
          'numeric': {
            'variables': [
              {'name': 'a', 'min': 2, 'max': 10, 'step': 2, 'decimals': 0},
              {'name': 'b', 'min': 1, 'max': 5, 'step': 1, 'decimals': 0},
            ],
            'formula': 'a + b * 2',
            'tolerance': {'mode': 'abs', 'value': 0.01},
          },
        }).then((r) => previewRes = r),
      );
      async.flushMicrotasks();
      expect(previewRes.$1, 200);
      final samples = listOf(mapOf(previewRes.$2)['samples']);
      expect(samples, hasLength(3));
      for (final s in samples) {
        final vals = mapOf(s['values']);
        expect(s['answer'], (vals['a'] as num) + (vals['b'] as num) * 2);
      }

      // Multi-item set with all 7 question types.
      late (int, Object?) made;
      unawaited(
        ask(b, 'POST', '/courses/$otherCid/activities', '', {
          'kind': 'set',
          'title': 'All types',
          'items': [
            {
              'type': 'single',
              'prompt': 'Single + other',
              'allow_other': true,
              'options': [
                {'label': 'Yes', 'is_correct': true},
                {'label': 'No', 'is_correct': false},
              ],
            },
            {
              'type': 'multi',
              'prompt': 'Multi',
              'options': [
                {'label': 'X', 'is_correct': true},
                {'label': 'Y', 'is_correct': true},
                {'label': 'Z', 'is_correct': false},
              ],
            },
            {'type': 'text', 'prompt': 'Text'},
            {'type': 'image', 'prompt': 'Image'},
            {
              'type': 'hotspot',
              'prompt': 'Tap box',
              'media_file_id': 'demo-img',
              'hotspot': {
                'aspect': 1.0,
                'tolerance': 0.02,
                'regions': [
                  {'shape': 'rect', 'x': 0.2, 'y': 0.2, 'w': 0.4, 'h': 0.4},
                ],
              },
            },
            {
              'type': 'numeric',
              'prompt': 'Half of {{x}}',
              'numeric': {
                'variables': [
                  {'name': 'x', 'min': 10, 'max': 50, 'step': 10, 'decimals': 0},
                ],
                'formula': 'x / 2',
                'tolerance': {'mode': 'rel', 'value': 0.01},
              },
            },
            {
              'type': 'ordering',
              'prompt': 'Order the steps',
              'ordering': {
                'steps': [
                  {'text': 'First'},
                  {'text': 'Second'},
                  {'text': 'Third'},
                  {'text': 'Fourth'},
                ],
                'interchangeable': <int>[],
              },
            },
          ],
        }).then((r) => made = r),
      );
      async.flushMicrotasks();
      expect(made.$1, 201);
      final setId = mapOf(made.$2)['id'] as String;

      unawaited(ask(b, 'POST', '/activities/$setId/open', '', {'duration_sec': 60}));
      async.elapse(const Duration(seconds: 25));
      unawaited(ask(b, 'POST', '/activities/$setId/close'));
      async.elapse(const Duration(seconds: 3));

      final state = foldFrames(frames);
      expect(state.settled[setId], isNotNull);

      late (int, Object?) statsRes;
      late (int, Object?) reviewRes;
      unawaited(ask(b, 'GET', '/activities/$setId/stats').then((r) => statsRes = r));
      unawaited(ask(b, 'GET', '/activities/$setId/review').then((r) => reviewRes = r));
      async.flushMicrotasks();

      final stats = ActivityStats.fromJson(mapOf(mapOf(statsRes.$2)['stats']));
      expect(stats.answeredCount, greaterThan(0));
      expect(stats.items, hasLength(7));
      expect(stats.items[0].otherCount, isNotNull);
      expect(stats.items[0].correctCount, isNotNull);
      expect(stats.items[1].correctCount, isNotNull);
      expect(stats.items[4].points, isNotEmpty);
      expect(stats.items[5].correctCount, isNotNull);
      expect(stats.items[6].ordering, isNotNull);
      expect(stats.items[6].ordering!.count, greaterThan(0));
      expect(stats.items[6].ordering!.steps, hasLength(4));

      final review = ActivityReview.fromJson(mapOf(reviewRes.$2));
      expect(review.itemCount, 7);
      expect(review.keyedItemCount, 5);
      expect(review.students, isNotEmpty);

      unawaited(sub.cancel());
      unawaited(conn.close());
    });
  });

  test('students never receive answer keys before reveal, and see them after reveal', () {
    fakeAsync((async) {
      final b = DemoBackend(student: true, random: Random(5));
      late (int, Object?) made;
      unawaited(
        ask(b, 'POST', '/courses/$otherCid/activities', '', {
          'kind': 'set',
          'title': 'Secret key test',
          'items': [
            {
              'type': 'single',
              'prompt': 'Pick right',
              'options': [
                {'label': 'Right', 'is_correct': true},
                {'label': 'Wrong', 'is_correct': false},
              ],
            },
            {
              'type': 'numeric',
              'prompt': 'Double {{n}}',
              'numeric': {
                'variables': [
                  {'name': 'n', 'min': 4, 'max': 4, 'step': 1, 'decimals': 0},
                ],
                'formula': 'n * 2',
                'tolerance': {'mode': 'abs', 'value': 0.01},
              },
            },
          ],
        }).then((r) => made = r),
      );
      async.flushMicrotasks();
      expect(made.$1, 201);
      final created = Activity.fromJson(mapOf(made.$2));
      final singleId = created.items[0].id!;
      final rightOptId = created.items[0].options[0].id!;
      final numId = created.items[1].id!;

      unawaited(ask(b, 'POST', '/activities/${created.id}/open', '', const <String, dynamic>{}));
      async.flushMicrotasks();

      // Before reveal: detail hides keys & expected; stats is 403 live.errNotRevealed; my-response hides is_correct.
      late (int, Object?) beforeDetail;
      late (int, Object?) statsRes;
      late (int, Object?) subRes;
      late (int, Object?) mineBefore;
      unawaited(ask(b, 'GET', '/activities/${created.id}').then((r) => beforeDetail = r));
      unawaited(ask(b, 'GET', '/activities/${created.id}/stats').then((r) => statsRes = r));
      unawaited(
        ask(b, 'POST', '/activities/${created.id}/submission', '', {
          'answers': [
            {
              'item_id': singleId,
              'answer': {
                'options': [rightOptId],
              },
            },
            {
              'item_id': numId,
              'answer': {'number': 8},
            },
          ],
        }).then((r) => subRes = r),
      );
      unawaited(ask(b, 'GET', '/activities/${created.id}/my-response').then((r) => mineBefore = r));
      async.flushMicrotasks();

      final beforeAct = Activity.fromJson(mapOf(beforeDetail.$2));
      expect(beforeAct.items[0].options.every((o) => o.isCorrect == null), isTrue);
      expect(beforeAct.items[1].prompt, 'Double 4');
      expect(beforeAct.items[1].expected, isNull);
      expect(beforeAct.items[1].numeric, isNull);
      expect((statsRes.$1, codeOf(statsRes.$2)), (403, 'live.errNotRevealed'));
      expect(subRes.$1, 200);
      expect(SubmissionReceipt.fromJson(mapOf(subRes.$2)).answers, hasLength(2));
      expect(MyResponse.fromJson(mapOf(mineBefore.$2)).results.every((r) => r.isCorrect == null), isTrue);

      // After reveal: detail exposes keys & expected; stats succeeds; my-response exposes is_correct.
      late (int, Object?) afterDetail;
      late (int, Object?) statsAfter;
      late (int, Object?) mineAfter;
      unawaited(ask(b, 'PATCH', '/activities/${created.id}/live', '', {'revealed': true}));
      unawaited(ask(b, 'GET', '/activities/${created.id}').then((r) => afterDetail = r));
      unawaited(ask(b, 'GET', '/activities/${created.id}/stats').then((r) => statsAfter = r));
      unawaited(ask(b, 'GET', '/activities/${created.id}/my-response').then((r) => mineAfter = r));
      unawaited(ask(b, 'POST', '/activities/${created.id}/close'));
      async.elapse(const Duration(seconds: 2));

      final afterAct = Activity.fromJson(mapOf(afterDetail.$2));
      expect(afterAct.items[0].options[0].isCorrect, isTrue);
      expect(afterAct.items[1].expected, 8.0);
      expect(statsAfter.$1, 200);
      expect(MyResponse.fromJson(mapOf(mineAfter.$2)).results.every((r) => r.isCorrect == true), isTrue);
    });
  });

  test('exams and peer reviews work end-to-end for teachers and students', () {
    fakeAsync((async) {
      // Teacher creates and runs an exam, then rescores a text item and grades responses.
      final teacher = DemoBackend(random: Random(31));
      final tFrames = <Map<String, dynamic>>[];
      final tConn = teacher.connect(liveUri(otherCid), const []);
      final tSub = tConn.stream.listen((f) => tFrames.add(jsonDecode(f! as String) as Map<String, dynamic>));

      late (int, Object?) examMade;
      unawaited(
        ask(teacher, 'POST', '/courses/$otherCid/activities', '', {
          'kind': 'exam',
          'title': 'Mini exam',
          'duration_sec': 120,
          'exam': {'monitor': true, 'score_on_submit': true, 'review': 'full'},
          'items': [
            {
              'type': 'single',
              'prompt': '1+1?',
              'points': 5,
              'options': [
                {'label': '2', 'is_correct': true},
                {'label': '3', 'is_correct': false},
              ],
            },
            {'type': 'text', 'prompt': 'Keyword?', 'points': 5, 'correct_text': 'marketing'},
          ],
        }).then((r) => examMade = r),
      );
      async.flushMicrotasks();
      expect(examMade.$1, 201);
      final exam = Activity.fromJson(mapOf(examMade.$2));
      final textItemId = exam.items[1].id!;

      unawaited(ask(teacher, 'POST', '/activities/${exam.id}/open', '', const <String, dynamic>{}));
      async.elapse(const Duration(seconds: 15));
      expect(tFrames.map((f) => f['type']), contains('exam.submitted'));

      unawaited(ask(teacher, 'POST', '/activities/${exam.id}/close'));
      async.elapse(const Duration(seconds: 2));

      late (int, Object?) examStatsRes;
      unawaited(ask(teacher, 'GET', '/activities/${exam.id}/exam-stats').then((r) => examStatsRes = r));
      async.flushMicrotasks();
      final eStats = ExamStats.fromJson(mapOf(examStatsRes.$2));
      expect(eStats.submittedCount, greaterThan(0));
      expect(eStats.items, hasLength(2));

      // Rescoring the text item updates responses & returns regraded count.
      late (int, Object?) keyRes;
      unawaited(
        ask(teacher, 'PUT', '/activities/${exam.id}/items/$textItemId/correct-text', '', {
          'rev': exam.rev,
          'correct_text': 'marketing\nbranding',
        }).then((r) => keyRes = r),
      );
      async.flushMicrotasks();
      expect(keyRes.$1, 200);
      expect(mapOf(keyRes.$2)['regraded'], greaterThan(0));

      // Student sits a newly opened exam: entry -> get -> draft -> monitor-events -> submission -> my-response.
      final stu = DemoBackend(student: true, random: Random(37));
      late (int, Object?) stuExamMade;
      unawaited(
        ask(stu, 'POST', '/courses/$otherCid/activities', '', {
          'kind': 'exam',
          'title': 'Student sitting exam',
          'duration_sec': 120,
          'exam': {'monitor': true, 'score_on_submit': true},
          'items': [
            {
              'type': 'single',
              'prompt': 'Pick 2',
              'points': 10,
              'options': [
                {'label': '2', 'is_correct': true},
                {'label': '4', 'is_correct': false},
              ],
            },
          ],
        }).then((r) => stuExamMade = r),
      );
      async.flushMicrotasks();
      final sExam = Activity.fromJson(mapOf(stuExamMade.$2));
      final sItemId = sExam.items.first.id!;
      final sOptId = sExam.items.first.options.first.id!;

      unawaited(ask(stu, 'POST', '/activities/${sExam.id}/open', '', const <String, dynamic>{}));
      async.flushMicrotasks();

      late (int, Object?) entryRes;
      unawaited(ask(stu, 'GET', '/activities/${sExam.id}/exam-entry').then((r) => entryRes = r));
      async.flushMicrotasks();
      expect(ExamEntry.fromJson(mapOf(entryRes.$2)).state, ExamEntryState.ready);

      late (int, Object?) paperRes;
      unawaited(ask(stu, 'GET', '/activities/${sExam.id}').then((r) => paperRes = r));
      async.flushMicrotasks();
      final paper = Activity.fromJson(mapOf(paperRes.$2));
      expect(paper.mySubmission?.status, 'in_progress');
      expect(paper.items.first.options.every((o) => o.isCorrect == null), isTrue);

      // Draft save + read + monitor event.
      late (int, Object?) draftPut;
      late (int, Object?) draftGet;
      late (int, Object?) monPost;
      late (int, Object?) monGet;
      unawaited(
        ask(stu, 'PUT', '/activities/${sExam.id}/draft', '', {
          'seq': 1,
          'answers': [
            {
              'item_id': sItemId,
              'answer': {
                'options': [sOptId],
              },
            },
          ],
        }).then((r) => draftPut = r),
      );
      unawaited(ask(stu, 'GET', '/activities/${sExam.id}/draft').then((r) => draftGet = r));
      unawaited(
        ask(stu, 'POST', '/activities/${sExam.id}/monitor-events', '', {
          'run_no': 1,
          'events': [
            {'kind': 'leave', 'duration_ms': 8000},
          ],
        }).then((r) => monPost = r),
      );
      unawaited(ask(stu, 'GET', '/activities/${sExam.id}/monitor').then((r) => monGet = r));
      async.flushMicrotasks();
      expect(mapOf(draftPut.$2)['saved'], 1);
      expect(mapOf(draftGet.$2)['draft'], isNotNull);
      expect(mapOf(monPost.$2)['stored'], 1);
      final monView = MonitorView.fromJson(mapOf(monGet.$2));
      expect(monView.events, hasLength(1));

      // Submit from draft with early score.
      late (int, Object?) submitRes;
      unawaited(ask(stu, 'POST', '/activities/${sExam.id}/submission', '', {'from_draft': true}).then((r) => submitRes = r));
      async.flushMicrotasks();
      final receipt = SubmissionReceipt.fromJson(mapOf(submitRes.$2));
      expect(receipt.fromDraft, isTrue);
      expect(receipt.earlyScore?.score, 10.0);

      // Peer review created, opened, collects simulated reviews, closed, reviewed.
      late (int, Object?) peerMade;
      unawaited(
        ask(teacher, 'POST', '/courses/$cid/activities', '', {
          'kind': 'peer',
          'title': 'Demo peer',
          'peer': {
            'mode': 'inter',
            'criteria': [
              {'name': 'Clarity', 'max_score': 5},
            ],
          },
        }).then((r) => peerMade = r),
      );
      async.flushMicrotasks();
      expect(peerMade.$1, 201);
      final peerId = mapOf(peerMade.$2)['id'] as String;
      unawaited(ask(teacher, 'POST', '/activities/$peerId/open', '', {'duration_sec': 30}));
      async.flushMicrotasks();
      unawaited(
        ask(teacher, 'PUT', '/activities/$peerId/peer/targets', '', {
          'group_ids': ['demo-group-1'],
        }),
      );
      async.elapse(const Duration(seconds: 10));
      unawaited(ask(teacher, 'POST', '/activities/$peerId/close'));
      async.elapse(const Duration(seconds: 2));
      late (int, Object?) peerReview;
      unawaited(ask(teacher, 'GET', '/activities/$peerId/review').then((r) => peerReview = r));
      async.flushMicrotasks();
      expect(ActivityReview.fromJson(mapOf(peerReview.$2)).respondentCount, greaterThan(0));

      async.elapse(const Duration(minutes: 3));
      unawaited(tSub.cancel());
      unawaited(tConn.close());
    });
  });

  test('draws, live feedback, 30s pulse, Q&A wall and projector work with live events', () {
    fakeAsync((async) {
      final b = DemoBackend(random: Random(41));
      final frames = <Map<String, dynamic>>[];
      final conn = b.connect(liveUri(otherCid), const []);
      final sub = conn.stream.listen((f) => frames.add(jsonDecode(f! as String) as Map<String, dynamic>));
      conn.send(jsonEncode({'type': 'hello'}));
      async.flushMicrotasks();

      // Draws: all students & refusal on anonymous activity.
      late (int, Object?) drawAll;
      unawaited(ask(b, 'POST', '/courses/$otherCid/draws', '', {'scope': 'all', 'count': 2}).then((r) => drawAll = r));
      async.flushMicrotasks();
      final drawn = DrawResult.fromJson(mapOf(drawAll.$2));
      expect(drawn.users, hasLength(2));
      expect(frames.map((f) => f['type']), contains('draw.result'));

      late (int, Object?) anonAct;
      unawaited(
        ask(b, 'POST', '/courses/$otherCid/activities', '', {
          'kind': 'question',
          'title': 'Anon',
          'anonymous': true,
          'items': [
            {'type': 'text', 'prompt': 'Say hi'},
          ],
        }).then((r) => anonAct = r),
      );
      async.flushMicrotasks();
      late (int, Object?) anonDraw;
      unawaited(
        ask(b, 'POST', '/courses/$otherCid/draws', '', {
          'scope': 'answered',
          'count': 1,
          'activity_id': mapOf(anonAct.$2)['id'],
        }).then((r) => anonDraw = r),
      );
      async.flushMicrotasks();
      expect((anonDraw.$1, codeOf(anonDraw.$2)), (409, 'draw.errAnonymous'));

      // Live feedback: open -> simulated reactions -> reset -> close -> vote refused.
      late (int, Object?) fbOpen;
      unawaited(ask(b, 'PUT', '/courses/$otherCid/live-feedback', '', {'open': true}).then((r) => fbOpen = r));
      async.flushMicrotasks();
      expect(LiveFeedback.fromJson(mapOf(fbOpen.$2)).open, isTrue);
      async.elapse(const Duration(seconds: 6));
      expect(foldFrames(frames).feedback.responders, greaterThan(0));

      late (int, Object?) fbReset;
      unawaited(ask(b, 'POST', '/courses/$otherCid/live-feedback/reset').then((r) => fbReset = r));
      async.flushMicrotasks();
      expect(LiveFeedback.fromJson(mapOf(fbReset.$2)).round, 2);

      unawaited(ask(b, 'PUT', '/courses/$otherCid/live-feedback', '', {'open': false}));
      late (int, Object?) fbClosedVote;
      unawaited(ask(b, 'PUT', '/courses/$otherCid/live-feedback/mine', '', {'choice': 'ok'}).then((r) => fbClosedVote = r));
      async.flushMicrotasks();
      expect((fbClosedVote.$1, codeOf(fbClosedVote.$2)), (409, 'feedback.errClosed'));

      // 30s pulse: start -> simulated responses -> auto-end at 30s -> vote refused after end.
      late (int, Object?) pulseStart;
      unawaited(ask(b, 'POST', '/courses/$otherCid/live-feedback/pulse').then((r) => pulseStart = r));
      async.flushMicrotasks();
      expect(LivePulse.fromJson(mapOf(pulseStart.$2)).endsAt, isNotNull);
      async.elapse(const Duration(seconds: 31));
      final afterPulse = foldFrames(frames).pulse;
      expect(afterPulse.endsAt, isNull);
      expect(afterPulse.results, hasLength(1));
      expect(afterPulse.results.first.counts, isNotNull);

      late (int, Object?) latePulseVote;
      unawaited(
        ask(b, 'PUT', '/courses/$otherCid/live-feedback/pulse/mine', '', {'understanding': 'clear'}).then((r) => latePulseVote = r),
      );
      async.flushMicrotasks();
      expect((latePulseVote.$1, codeOf(latePulseVote.$2)), (409, 'feedback.errPulseOver'));

      // Q&A wall (teacher): open -> simulated student questions & votes -> moderate -> clear.
      unawaited(ask(b, 'PUT', '/courses/$otherCid/live-qa', '', {'open': true}));
      async.elapse(const Duration(seconds: 9));
      final qaAfterSim = foldFrames(frames).qa;
      expect(qaAfterSim.questions.length, greaterThanOrEqualTo(2));
      final qid = qaAfterSim.questions.keys.first;
      late (int, Object?) modRes;
      unawaited(
        ask(b, 'PATCH', '/courses/$otherCid/live-qa/questions/$qid', '', {'pinned': true, 'answered': true}).then((r) => modRes = r),
      );
      async.flushMicrotasks();
      final modQ = QaQuestion.fromJson(mapOf(modRes.$2));
      expect((modQ.pinned, modQ.answered), (true, true));
      unawaited(ask(b, 'POST', '/courses/$otherCid/live-qa/clear'));
      async.flushMicrotasks();
      expect(foldFrames(frames).qa.questions, isEmpty);

      // Q&A wall (student): ask -> cannot vote own question -> teacher marks answered after 4s -> withdraw.
      final stu = DemoBackend(student: true, random: Random(43));
      final sFrames = <Map<String, dynamic>>[];
      final sConn = stu.connect(liveUri(cid), const []);
      final sSub = sConn.stream.listen((f) => sFrames.add(jsonDecode(f! as String) as Map<String, dynamic>));
      sConn.send(jsonEncode({'type': 'hello'}));
      async.flushMicrotasks();
      unawaited(ask(stu, 'PUT', '/courses/$cid/live-qa', '', {'open': true}));
      late (int, Object?) asked;
      unawaited(ask(stu, 'POST', '/courses/$cid/live-qa/questions', '', {'text': 'Will slides be posted?'}).then((r) => asked = r));
      async.flushMicrotasks();
      expect(asked.$1, 201);
      final myQ = QaQuestion.fromJson(mapOf(asked.$2));
      late (int, Object?) selfVote;
      unawaited(ask(stu, 'PUT', '/courses/$cid/live-qa/questions/${myQ.id}/vote', '', {'up': true}).then((r) => selfVote = r));
      async.flushMicrotasks();
      expect((selfVote.$1, codeOf(selfVote.$2)), (409, 'qa.errOwnQuestion'));
      async.elapse(const Duration(seconds: 5));
      expect(foldFrames(sFrames).qa.questions[myQ.id]?.answered, isTrue);
      late (int, Object?) withdrew;
      unawaited(ask(stu, 'DELETE', '/courses/$cid/live-qa/questions/${myQ.id}').then((r) => withdrew = r));
      async.flushMicrotasks();
      expect(withdrew.$1, 204);

      // Projector: PUT persists cursor, emits projector.cursor, and counts projector sockets.
      final projConn = b.connect(liveUri(otherCid), const []);
      projConn.send(
        jsonEncode({
          'type': 'view',
          'data': {'mode': 'projector'},
        }),
      );
      async.flushMicrotasks();
      late (int, Object?) putProj;
      late (int, Object?) getProj;
      late (int, Object?) badProj;
      unawaited(
        ask(b, 'PUT', '/courses/$otherCid/projector', '', {'activity_id': mapOf(anonAct.$2)['id'], 'item': 2}).then((r) => putProj = r),
      );
      unawaited(ask(b, 'GET', '/courses/$otherCid/projector').then((r) => getProj = r));
      unawaited(ask(b, 'PUT', '/courses/$otherCid/projector', '', {'activity_id': 'missing', 'item': 0}).then((r) => badProj = r));
      async.flushMicrotasks();
      final cursor = ProjectorCursor.fromJson(mapOf(putProj.$2));
      expect(cursor.activityId, mapOf(anonAct.$2)['id']);
      expect(cursor.item, 2);
      expect(cursor.screens, 1);
      expect(ProjectorCursor.fromJson(mapOf(getProj.$2)).item, 2);
      expect(badProj.$1, 404);
      expect(frames.map((f) => f['type']), contains('projector.cursor'));

      async.elapse(const Duration(minutes: 10));
      unawaited(sub.cancel());
      unawaited(sSub.cancel());
      unawaited(conn.close());
      unawaited(sConn.close());
      unawaited(projConn.close());
    });
  });

  test('the class has given feedback when the teacher arrives', () async {
    final (_, live) = await ask(DemoBackend(), 'GET', '/courses/$cid/live');
    final feedback = (live! as Map)['feedback'] as Map;
    expect(feedback['responders'], 24);
    expect(feedback['counts'], {'ok': 17, 'lost': 3, 'fast': 3, 'slow': 1});
  });
}
