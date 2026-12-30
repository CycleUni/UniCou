import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/home/home_models.dart';
import 'package:unicou_app/features/periods/period_models.dart';

/// API contract drift: the models must read the main responses as the server writes them.
///
/// Every fixture (`test/fixtures/contract/*.json`, see `manifest.json` and `api/scripts/export-contract-fixtures.mjs`)
/// is filled with values that differ from every default the models fall back on (`has_password` is `false` where the
/// model defaults to `true` …). A renamed or dropped key then shows up as a default and fails here, instead of the app
/// silently showing a default for a field the server still sends under another name.
Map<String, dynamic> fixture(String name) =>
    jsonDecode(File('test/fixtures/contract/$name.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('every fixture in the manifest exists, and every fixture file is in the manifest', () {
    final manifest = fixture('manifest');
    final listed = {for (final f in manifest['fixtures'] as List<dynamic>) (f as Map)['file'] as String};
    final onDisk = {
      for (final f in Directory('test/fixtures/contract').listSync().whereType<File>())
        if (!f.path.endsWith('manifest.json')) f.uri.pathSegments.last,
    };
    expect(onDisk, listed);
  });

  test('me: GET /me', () {
    final me = SignedIn.fromJson(fixture('me'));
    expect(me.userId, 'u-7f3');
    expect(me.role, GlobalRole.teacher);
    expect(me.displayName, '周老師');
    expect(me.email, 't@example.edu');
    expect(me.emailVerified, isFalse);
    expect(me.locale, 'en');
    expect(me.defaultStudentNo, 'B09901234');
    expect(me.notifyPrefs.announcement, isFalse);
    expect(me.notifyPrefs.activityOpen, isFalse);
    expect(me.notifyPrefs.examMakeup, isFalse);
    expect(me.notifyPrefs.teacherApplication, isFalse);
    expect(me.notifyPrefs.scoreChange, isFalse);
    expect(me.periods.source, PeriodSource.school);
    expect(me.periods.periods.single.label, 'X');
    expect(me.school, const SchoolRef(id: 'sch-1', name: 'Example University'));
    expect(me.schoolManaged, isTrue);
    expect(me.hasPassword, isFalse);
    expect(me.googleLinked, isTrue);
    expect(me.attendanceShowOnHome, isFalse);
    expect(me.attendanceDefaults, const AttendanceDefaults(onTimeMin: 7, lateMin: 13, recordLate: false, codeRequired: true));
    expect(me.username, 'teach_zhou');
    expect(me.avatarUrl, 'https://lh3.googleusercontent.com/a/zhou=s96-c');
    expect(me.timetableVisibility, TimetableVisibility.friends);
    expect(me.friendRequestsOpen, isFalse);
    expect(me.dismissedHints, ['onboarding', 'tip-2']);
    expect(me.termsVersion, '2026-03');
    expect(me.termsAccepted, isTrue);
  });

  test('courses: GET /courses row', () {
    final rows = (fixture('courses')['results'] as List<dynamic>).cast<Map<String, dynamic>>();
    final c = CourseSummary.fromJson(rows.single);
    expect(c.id, 'c-91');
    expect(c.title, 'Calculus II');
    expect(c.semester, '2026-1');
    expect(c.role, CourseRole.ta);
    expect(c.createdAt, 1750000000000);
    expect(c.visibleToStudents, isFalse);
    expect(c.archivedAt, 1760000000000);
    expect(c.ownerName, 'Prof. Lin');
    expect(c.isSample, isTrue);
    expect(c.startsAt, 1750000000001);
    expect(c.endsAt, 1760000000002);
    expect(c.region, 'tw');
    expect(c.dateMode, CourseDateMode.range);
    expect(c.periods.source, PeriodSource.course);
    expect(c.periods.periods.map((p) => p.label), ['A', 'B']);
    final m = c.meetings.single;
    expect((m.id, m.weekday, m.periodFrom, m.periodTo), ('m-1', 3, 1, 1));
    expect((m.startTime, m.endTime, m.fromLabel, m.toLabel, m.location), ('08:55', '09:40', 'B', 'B', 'Room 204'));
  });

  test('activities: GET /courses/:cid/activities/:aid (staff view)', () {
    final a = Activity.fromJson(fixture('activity'));
    expect(a.id, 'a-5');
    expect(a.courseId, 'c-91');
    expect(a.folderId, 'f-2');
    expect(a.kind, 'question');
    expect(a.title, 'Warm-up');
    expect(a.status, 'closed');
    expect(a.answerMode, 'group');
    expect(a.anonymous, isTrue);
    expect(a.allowRevise, isTrue);
    expect(a.revealed, isTrue);
    expect(a.showNames, isTrue);
    expect(a.rev, 9);
    expect(a.responseCount, 31);
    expect(a.durationSec, 90);
    expect(a.openedAt, 1750000100000);
    expect(a.endsAt, 1750000190000);
    expect(a.closedAt, 1750000195000);
    expect(a.runNo, 3);
    expect(a.createdAt, 1750000000500);
    expect(a.tags, ['limits', 'week1']);
    final i = a.items.single;
    expect(i.id, 'i-1');
    expect(i.type, 'single');
    expect(i.prompt, '2 + 2 = ?');
    expect(i.allowOther, isTrue);
    expect(i.options.map((o) => (o.id, o.label, o.isCorrect, o.misconception)), [
      ('o-1', '3', false, 'off by one'),
      ('o-2', '4', true, null),
    ]);
  });

  test('exam submit: the receipt of a set submission', () {
    final r = SubmissionReceipt.fromJson(fixture('exam_submit'));
    expect(r.submissionId, 's-44');
    expect(r.rev, 2);
    expect(r.acceptedAt, 1750000300000);
    expect(r.endsAt, 1750000900000);
    expect(r.reviseAllowed, isTrue);
    expect(r.answers, {'i-1': 2, 'i-2': 5});
  });

  test('live snapshot: every module folds its part', () {
    final snap = fixture('live_snapshot');
    final s = reduceLive(const LiveState(), LiveEnvelope(type: 'snapshot', seq: 12, ts: 1750000000000, data: snap));
    expect(s.synced, isTrue);

    final at = s.attendance['at-1']!;
    expect(
      (at.phase, at.mode, at.title, at.openedAt, at.onTimeUntil, at.closesAt, at.codeRequired),
      ('closing', 'gps', 'Week 3', 1750000000100, 1750000300000, 1750000600000, true),
    );
    expect((at.mine!.status, at.mine!.checkedInAt, at.mine!.gpsFlag), ('late', 1750000400000, 'out_of_range'));

    final a = s.activities['a-5']!;
    expect((a.runNo, a.phase, a.title, a.kind, a.answerMode), (3, 'open', 'Quick poll', 'set', 'group'));
    expect((a.anonymous, a.allowRevise, a.revealed), (true, true, false));
    expect((a.openedAt, a.endsAt), (1750000100000, 1750000190000));
    expect(a.items.single['prompt'], '2 + 2 = ?');
    expect((a.myWindowState, a.myEndsAt), ('extended', 1750000500000));
    expect(a.mine, {'i-1': 4});
    expect((a.revoted, a.confidence, a.reason, a.held), (true, true, true, true));
    expect(a.group, {'group_id': 'g-1', 'group_name': 'Team 1'});

    final f = s.feedback;
    expect((f.open, f.openedAt, f.round, f.responders), (true, 1750000050000, 3, 7));
    expect(f.counts, {'ok': 5, 'lost': 2});
    expect(f.trend.single.at, 1750000060000);
    expect((f.mine, f.mineExpiresAt), ('lost', 1750000900000));

    final p = s.pulse;
    expect((p.round, p.endsAt, p.responders, p.answered), (6, 1750000130000, 12, true));
    final r = p.results.single;
    expect((r.round, r.responders), (5, 20));
    expect(r.alerts, ['slow_down']);
    expect(r.counts, {
      'pace': {'slow': 3, 'ok': 15, 'fast': 2},
    });

    final q = s.qa;
    expect((q.open, q.openedAt), (true, 1750000020000));
    final qq = q.questions['q-1']!;
    expect(
      (qq.text, qq.createdAt, qq.votes, qq.answered, qq.pinned, qq.hidden, qq.mine, qq.voted),
      ('Why?', 1750000030000, 3, true, true, false, true, true),
    );
  });

  test('home: GET /me/home', () {
    final h = HomeSummary.fromJson(fixture('home'), receivedAt: 1750000000500);
    expect(h.serverNow, 1750000000000);
    expect(h.offsetMs, -500);
    expect(h.unreadCount, 3);
    expect(h.friendRequests, 2);
    final l = h.live.single;
    expect(
      (l.courseId, l.courseTitle, l.kind, l.id, l.title, l.activityKind),
      ('c-91', 'Calculus II', 'activity', 'a-5', 'Quick poll', 'set'),
    );
    expect((l.openedAt, l.endsAt, l.role, l.done), (1750000100000, 1750000190000, CourseRole.owner, true));
    final t = h.today.single;
    expect((t.courseId, t.meetingId, t.startTime, t.endTime, t.periodFrom, t.periodTo), ('c-91', 'm-1', '08:55', '09:40', 1, 1));
    expect((t.fromLabel, t.toLabel, t.location, t.personal), ('B', 'B', 'Room 204', true));
    final d = h.todo.single;
    expect(
      (d.kind, d.assignmentId, d.title, d.dueAt, d.submittedCount, d.rosterCount),
      ('assignment', 'h-3', 'HW 3', 1750100000000, 4, 30),
    );
    final n = h.announcements.single;
    expect((n.id, n.title, n.publishedAt, n.isRead), ('n-2', 'Room change', 1749999000000, false));
    expect((h.study.due, h.study.hasReviews, h.study.examTitle, h.study.examDaysLeft), (4, true, 'Midterm', 6));
  });
}
