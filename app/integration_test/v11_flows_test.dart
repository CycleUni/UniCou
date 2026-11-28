// M5-F08: v1.1 flows — group answering, a scored exam (hand-in → settle → grade → reveal) and peer review.
//
// Runs against a real local API (`npm run dev` in the backend, after `node scripts/seed-local.mjs`):
//
//   flutter test integration_test/v11_flows_test.dart -d flutter-tester --dart-define-from-file=build/dart-defines.json  (after: dart run tool/defines.dart)
//
// It drives the App's own client stack (ApiClient, LiveController / LiveSocket over a real WebSocket,
// ActivitiesRepository, ExamRepository, PeerRepository, GroupsRepository) on the Dart VM with the `native`
// client kind, like attendance_flow_test.dart. The plan's `-d chrome` variant cannot authenticate: the test
// runner page is served from a random localhost port that is not in the API's APP_ORIGINS (CORS / cookie
// origin check), so the browser run would fail before reaching the flow. (Flutter also refuses web devices
// for integration tests: "Web devices are not supported".)
//
// Only one student account is active locally (the seed script's; a roster-added account stays inactive
// until its e-mailed activation link is used, and local dev sends no mail). So the second group is made of
// a roster-added, never-activated classmate: it still counts for the group snapshot (active course
// membership), which is all the group stats denominator and the inter-group peer target need.
// Skips itself when the API is not running.
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/config/env.dart';
import 'package:unicou_app/core/network/providers.dart';
import 'package:unicou_app/core/network/token_stores.dart';
import 'package:unicou_app/core/platform/device_id.dart';
import 'package:unicou_app/core/realtime/live_controller.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/activities/activities_repository.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/courses/courses_repository.dart';
import 'package:unicou_app/features/exam/exam_repository.dart';
import 'package:unicou_app/features/peer/peer_models.dart';
import 'package:unicou_app/features/peer/peer_repository.dart';
import 'package:unicou_app/features/roster/groups_repository.dart';
import 'package:unicou_app/features/roster/roster_repository.dart';
import 'package:uuid/uuid.dart';

/// Local seed accounts (backend scripts/seed-local.mjs); the password is that script's development default.
const teacherEmail = 'teacher@unicou.test';
const studentEmail = 'student@unicou.test';
const seedPassword = String.fromEnvironment('SEED_PASSWORD', defaultValue: 'unicou-local-dev');

/// Cloudflare's dummy Turnstile token, accepted by the test secret in `.dev.vars`.
const turnstileDummy = 'XXXX.DUMMY.TOKEN.XXXX';

class _MemoryKv implements SecureKeyValue {
  final _m = <String, String>{};
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
  @override
  Future<void> delete(String key) async => _m.remove(key);
}

ProviderContainer _client(String device) => ProviderContainer(
  overrides: [
    tokenStoreProvider.overrideWithValue(NativeTokenStore(_MemoryKv())),
    connectivityChangesProvider.overrideWithValue(const Stream.empty()),
    deviceIdProvider.overrideWithValue(device),
  ],
);

/// Resolves when [test] holds for the course's live state (or fails after [timeout]).
Future<LiveState> _until(ProviderContainer c, String cid, bool Function(LiveState) test, {Duration timeout = const Duration(seconds: 20)}) {
  final done = Completer<LiveState>();
  final sub = c.listen(liveProvider(cid), (_, s) {
    if (!done.isCompleted && test(s)) done.complete(s);
  }, fireImmediately: true);
  return done.future.timeout(timeout).whenComplete(sub.close);
}

Future<bool> _apiUp() async {
  try {
    final res = await Dio().get<Object>('${Env.apiBase}/api/v1/health');
    return res.statusCode == 200;
  } on Object {
    return false;
  }
}

/// A signed-in teacher and student, a fresh course with the student in it, both live sockets synced.
class _Class {
  _Class(this.teacher, this.student, this.courseId, this.studentId);
  final ProviderContainer teacher;
  final ProviderContainer student;
  final String courseId;
  final String studentId;

  /// T-ROS-08: group A = the student, group B = a roster-added (inactive) classmate.
  Future<({CourseGroup mine, CourseGroup other})> twoGroups() async {
    final roster = teacher.read(rosterRepositoryProvider);
    final mateEmail = 'it-mate-${const Uuid().v4()}@unicou.test';
    final added = await roster.add(courseId, email: mateEmail, displayName: 'IT 組員');
    expect(added.createdAccount, isTrue);
    final members = await roster.members(courseId);
    final mate = members.items.firstWhere((m) => m.email == mateEmail);
    expect(mate.activated, isFalse);
    final groups = teacher.read(groupsRepositoryProvider);
    final mine = await groups.create(courseId, name: 'A 組', userIds: [studentId]);
    final other = await groups.create(courseId, name: 'B 組', userIds: [mate.userId]);
    final view = await student.read(groupsRepositoryProvider).list(courseId);
    expect(view.groups.single.id, mine.id); // a student sees only their own group (S-ROS-01)
    return (mine: mine, other: other);
  }
}

Future<_Class> _setUpClass(String label) async {
  final teacher = _client('it-teacher-${const Uuid().v4()}');
  final student = _client('it-student-${const Uuid().v4()}');
  addTearDown(teacher.dispose);
  addTearDown(student.dispose);

  await teacher.read(sessionProvider).login(email: teacherEmail, password: seedPassword, turnstileToken: turnstileDummy);
  await student.read(sessionProvider).login(email: studentEmail, password: seedPassword, turnstileToken: turnstileDummy);
  expect(teacher.read(authStateProvider), isA<SignedIn>());
  final studentId = (student.read(authStateProvider) as SignedIn).userId;

  final course = await teacher.read(coursesRepositoryProvider).create(title: 'IT $label ${DateTime.now().toIso8601String()}');
  await teacher.read(rosterRepositoryProvider).add(course.id, email: studentEmail);

  // Keep both live providers alive for the whole flow (a page watching them plays this role in the app).
  final keepTeacher = teacher.listen(liveProvider(course.id), (_, _) {});
  final keepStudent = student.listen(liveProvider(course.id), (_, _) {});
  addTearDown(keepTeacher.close);
  addTearDown(keepStudent.close);
  await _until(teacher, course.id, (s) => s.status == LiveStatus.open && s.synced);
  await _until(student, course.id, (s) => s.status == LiveStatus.open && s.synced);
  return _Class(teacher, student, course.id, studentId);
}

void main() {
  // Widgets binding for AppLifecycleListener, but with real HTTP (the test binding mocks it).
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late bool up;
  setUpAll(() async => up = await _apiUp());

  test('group question: student answers for the group → teacher stats count groups → settles to D1', () async {
    if (!up) {
      markTestSkipped('API not running at ${Env.apiBase}');
      return;
    }
    final c = await _setUpClass('groups');
    final g = await c.twoGroups();

    // T-QST-09: a group single-choice question.
    final repo = c.teacher.read(activitiesRepositoryProvider);
    final q = await repo.create(
      c.courseId,
      const ActivityDraft(
        answerMode: 'group',
        durationSec: 120,
        items: [
          ActivityItem(
            type: 'single',
            prompt: '2 × 3 = ?',
            options: [
              ActivityOption(label: '6', isCorrect: true),
              ActivityOption(label: '5', isCorrect: false),
            ],
          ),
        ],
      ),
    );
    expect(q.answerMode, 'group');

    await repo.open(q.id);
    final pushed = await _until(c.student, c.courseId, (s) => s.activities[q.id]?.isOpen ?? false);
    final live = pushed.activities[q.id]!;
    expect(live.isGroup, isTrue);
    final item = ActivityItem.fromJson(live.items.single);
    // S-LIVE-08: the student learns which group they answer for (the broadcast `activity.opened` carries no
    // per-student group; the answer view reads it from the activity, like here).
    final asStudent = await c.student.read(activitiesRepositoryProvider).get(q.id);
    expect(asStudent.myGroup?.id, g.mine.id);

    final receipt = await c.student
        .read(activitiesRepositoryProvider)
        .answer(
          q.id,
          itemId: item.id!,
          answer: Answer(options: [item.options.first.id!]),
          idempotencyKey: const Uuid().v7(),
        );
    expect(receipt.rev, 1);

    // T-LIVE-04: counted per group — 1 of the 2 snapshotted groups.
    final updated = await _until(c.teacher, c.courseId, (s) => (s.activities[q.id]?.answeredCount ?? 0) == 1);
    final stats = ActivityStats.fromJson(updated.activities[q.id]!.stats!);
    expect(stats.rosterCount, 2);
    expect(stats.items.single.optionCounts[item.options.first.id], 1);
    expect(stats.items.single.answeredGroupIds, [g.mine.id]);
    final responses = await repo.responses(q.id);
    expect(responses.items.single.groupId, g.mine.id);

    final mine = await c.student.read(activitiesRepositoryProvider).myResponse(q.id);
    expect(mine.answerMode, 'group');
    expect(mine.group?.id, g.mine.id);
    expect(mine.results.single.submittedByMe, isTrue);

    await repo.close(q.id);
    await _until(c.teacher, c.courseId, (s) => !s.activities.containsKey(q.id), timeout: const Duration(seconds: 60));
    expect((await repo.get(q.id)).status, 'closed');
    final review = await repo.review(q.id);
    expect(review.groupCount, 2);
    expect(review.groups!.firstWhere((x) => x.id == g.mine.id).answered, isTrue);
    expect(review.groups!.firstWhere((x) => x.id == g.other.id).answered, isFalse);
    final d1 = await repo.stats(q.id);
    expect(d1!.items.single.optionCounts[item.options.first.id], 1);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('exam: student hands in → teacher closes → settle → grades the text item → stats → reveal → score', () async {
    if (!up) {
      markTestSkipped('API not running at ${Env.apiBase}');
      return;
    }
    final c = await _setUpClass('exam');

    // T-EXAM-01: a choice item (2 pts, auto-scored) and a text item (5 pts, graded by hand).
    final repo = c.teacher.read(activitiesRepositoryProvider);
    final exam = await repo.create(
      c.courseId,
      const ActivityDraft(
        kind: 'exam',
        title: 'IT 小考',
        durationSec: 600,
        exam: ExamSettings(),
        items: [
          ActivityItem(
            type: 'single',
            prompt: '水的化學式？',
            points: 2,
            options: [
              ActivityOption(label: 'H2O', isCorrect: true),
              ActivityOption(label: 'CO2', isCorrect: false),
            ],
          ),
          ActivityItem(type: 'text', prompt: '簡述光合作用。', points: 5, maxChars: 200),
        ],
      ),
    );
    expect(exam.kind, 'exam');
    expect(exam.totalPoints, 7);

    await repo.open(exam.id);
    await _until(c.student, c.courseId, (s) => s.activities[exam.id]?.isOpen ?? false);

    // S-EXAM-01: the student fetches the paper (no keys) and hands it in as a whole.
    final sRepo = c.student.read(activitiesRepositoryProvider);
    final paper = await sRepo.get(exam.id);
    expect(paper.items, hasLength(2));
    expect(paper.items.expand((i) => i.options).every((o) => o.isCorrect == null), isTrue);
    final choice = paper.items.firstWhere((i) => i.type == 'single');
    final text = paper.items.firstWhere((i) => i.type == 'text');
    final h2o = choice.options.firstWhere((o) => o.label == 'H2O');
    final receipt = await sRepo.submitSet(
      exam.id,
      answers: {
        choice.id!: Answer(options: [h2o.id!]),
        text.id!: const Answer(text: '植物利用光能把二氧化碳和水轉成葡萄糖與氧氣。'),
      },
      idempotencyKey: const Uuid().v7(),
    );
    expect(receipt.answers.keys.toSet(), {choice.id, text.id});
    final handedIn = await sRepo.myResponse(exam.id);
    expect(handedIn.submission?.handedIn, isTrue);
    expect(handedIn.submission?.totalScore, isNull); // scores only after reveal

    await _until(c.teacher, c.courseId, (s) => (s.activities[exam.id]?.submittedCount ?? 0) == 1);

    // T-LIVE-02: close → settles to D1.
    await repo.close(exam.id);
    await _until(c.teacher, c.courseId, (s) => !s.activities.containsKey(exam.id), timeout: const Duration(seconds: 60));
    expect((await repo.get(exam.id)).status, 'closed');

    // T-EXAM-05: grade the text answer (3 of 5).
    final examRepo = c.teacher.read(examRepositoryProvider);
    final toGrade = await examRepo.responses(exam.id, item: text.id);
    expect(toGrade.single.userId, c.studentId);
    expect(toGrade.single.score, isNull);
    final graded = await examRepo.grade(toGrade.single.responseId, score: 3, rev: toGrade.single.gradeRev);
    expect(graded.score, 3);
    expect(graded.submissionStatus, 'graded');
    expect(graded.totalScore, 5);

    // T-EXAM-06: totals and per-item numbers.
    final stats = await examRepo.stats(exam.id);
    expect(stats.totalPoints, 7);
    expect(stats.rosterCount, 1);
    expect(stats.submittedCount, 1); // handed in, graded included
    expect(stats.gradedCount, 1);
    expect(stats.notSubmittedCount, 0);
    expect(stats.average, 5);
    final me = stats.students.firstWhere((s) => s.userId == c.studentId);
    expect(me.autoScore, 2);
    expect(me.manualScore, 3);
    expect(me.totalScore, 5);
    final choiceStat = stats.items.firstWhere((i) => i.itemId == choice.id);
    expect(choiceStat.correctCount, 1);
    final textStat = stats.items.firstWhere((i) => i.itemId == text.id);
    expect(textStat.gradedCount, 1);
    expect(textStat.averageScore, 3);

    // T-LIVE-07 → S-EXAM-02: reveal → the student sees their score.
    await repo.patchLive(exam.id, revealed: true);
    final mine = await sRepo.myResponse(exam.id);
    expect(mine.submission?.status, 'graded');
    expect(mine.submission?.totalScore, 5);
    expect(mine.results.firstWhere((r) => r.itemId == choice.id).score, 2);
    expect(mine.results.firstWhere((r) => r.itemId == text.id).score, 3);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('peer review (inter-group): targets → student rates the other group → results with ranking → settles', () async {
    if (!up) {
      markTestSkipped('API not running at ${Env.apiBase}');
      return;
    }
    final c = await _setUpClass('peer');
    final g = await c.twoGroups();

    // T-PEER-01/02: two rated criteria, comments on the first.
    final peer = c.teacher.read(peerRepositoryProvider);
    final act = await peer.create(
      c.courseId,
      const PeerDraft(
        title: 'IT 互評',
        durationSec: 300,
        peer: PeerSettings(
          criteria: [
            PeerCriterion(name: '內容', maxScore: 5),
            PeerCriterion(name: '表達', maxScore: 5, commentEnabled: false),
          ],
        ),
      ),
    );
    expect(act.kind, 'peer');
    expect(act.peer?.mode, 'inter');

    final repo = c.teacher.read(activitiesRepositoryProvider);
    await repo.open(act.id);
    final opened = await _until(c.student, c.courseId, (s) => s.activities[act.id]?.isOpen ?? false);
    final livePeer = LivePeer.fromJson(opened.activities[act.id]!.peer!);
    final asStudent = await c.student.read(activitiesRepositoryProvider).get(act.id);
    expect(asStudent.peer?.myGroup?.id, g.mine.id);
    expect(livePeer.targets, isEmpty);
    final criteria = livePeer.criteria;
    expect(criteria, hasLength(2));

    // T-PEER-03: open group B for rating; the student's live state gets `peer.targets`.
    final targets = await peer.setTargets(act.id, [g.other.id]);
    expect(targets.groupIds, [g.other.id]);
    final withTargets = await _until(
      c.student,
      c.courseId,
      (s) => LivePeer.fromJson(s.activities[act.id]?.peer ?? const {}).targets.any((t) => t.groupId == g.other.id),
    );
    expect(LivePeer.fromJson(withTargets.activities[act.id]!.peer!).targets.single.groupName, 'B 組');

    // S-PEER-01: rate group B on every criterion.
    final receipt = await c.student
        .read(peerRepositoryProvider)
        .review(
          act.id,
          targetGroupId: g.other.id,
          scores: [
            PeerScore(criterionId: criteria[0].id!, score: 4, comment: '架構清楚'),
            PeerScore(criterionId: criteria[1].id!, score: 5),
          ],
          idempotencyKey: const Uuid().v7(),
        );
    expect(receipt.rev, 1);
    await _until(
      c.student,
      c.courseId,
      (s) => LivePeer.fromJson(s.activities[act.id]?.peer ?? const {}).reviewed.contains(peerGroupKey(g.other.id)),
    );

    // T-PEER-04: live results with averages, the comment and the ranking.
    final live = await peer.results(act.id);
    expect(live.source, 'live');
    expect(live.reviewerCount, 1);
    final b = live.targets.firstWhere((t) => t.groupId == g.other.id);
    expect(b.reviewerCount, 1);
    expect(b.totalAvg, 9);
    expect(b.rank, 1);
    expect(b.criteria.firstWhere((x) => x.criterionId == criteria[0].id).avg, 4);
    expect(b.comments.single.comment, '架構清楚');

    await repo.close(act.id);
    await _until(c.teacher, c.courseId, (s) => !s.activities.containsKey(act.id), timeout: const Duration(seconds: 60));
    expect((await repo.get(act.id)).status, 'closed');
    final settled = await peer.results(act.id);
    expect(settled.source, 'd1');
    final bd1 = settled.targets.firstWhere((t) => t.groupId == g.other.id);
    expect(bd1.totalAvg, 9);
    expect(bd1.rank, 1);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
