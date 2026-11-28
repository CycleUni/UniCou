// M3-F05: teacher plays a question → student answers → the teacher's chart updates → reveal answer.
//
// Runs against a real local API (`npm run dev` in the backend, after `node scripts/seed-local.mjs`):
//
//   flutter test integration_test/live_flow_test.dart -d flutter-tester
//
// It drives the App's own client stack (ApiClient, LiveController / LiveSocket over a real WebSocket,
// ActivitiesRepository) on the Dart VM with the `native` client kind, like attendance_flow_test.dart. The plan's `-d chrome` variant
// cannot authenticate: the test runner page is served from a random localhost port that is not in the
// API's APP_ORIGINS (CORS / cookie origin check), so the browser run would fail before reaching the flow.
// (Flutter also refuses web devices for integration tests: "Web devices are not supported".)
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

void main() {
  // Widgets binding for AppLifecycleListener, but with real HTTP (the test binding mocks it).
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late bool up;
  setUpAll(() async => up = await _apiUp());

  test('teacher plays → student answers → teacher chart updates → reveal → settles to D1', () async {
    if (!up) {
      markTestSkipped('API not running at ${Env.apiBase}');
      return;
    }
    final teacher = _client('it-teacher-${const Uuid().v4()}');
    final student = _client('it-student-${const Uuid().v4()}');
    addTearDown(teacher.dispose);
    addTearDown(student.dispose);

    await teacher.read(sessionProvider).login(email: teacherEmail, password: seedPassword, turnstileToken: turnstileDummy);
    await student.read(sessionProvider).login(email: studentEmail, password: seedPassword, turnstileToken: turnstileDummy);
    expect(teacher.read(authStateProvider), isA<SignedIn>());

    final course = await teacher.read(coursesRepositoryProvider).create(title: 'IT live ${DateTime.now().toIso8601String()}');
    await teacher.read(rosterRepositoryProvider).add(course.id, email: studentEmail);

    final keepTeacher = teacher.listen(liveProvider(course.id), (_, _) {});
    final keepStudent = student.listen(liveProvider(course.id), (_, _) {});
    addTearDown(keepTeacher.close);
    addTearDown(keepStudent.close);
    await _until(teacher, course.id, (s) => s.status == LiveStatus.open && s.synced);
    await _until(student, course.id, (s) => s.status == LiveStatus.open && s.synced);

    // T-QST-02: a single-choice question with a key.
    final repo = teacher.read(activitiesRepositoryProvider);
    final q = await repo.create(
      course.id,
      const ActivityDraft(
        durationSec: 120,
        items: [
          ActivityItem(
            type: 'single',
            prompt: '1 + 1 = ?',
            options: [
              ActivityOption(label: '2', isCorrect: true),
              ActivityOption(label: '3', isCorrect: false),
            ],
          ),
        ],
      ),
    );
    expect(q.status, 'ready');

    // T-LIVE-01 → S-LIVE-01: the student receives it without the key.
    await repo.open(q.id);
    final pushed = await _until(student, course.id, (s) => s.activities[q.id]?.isOpen ?? false);
    final items = [for (final i in pushed.activities[q.id]!.items) ActivityItem.fromJson(i)];
    expect(items.single.options.every((o) => o.isCorrect == null), isTrue);

    // S-LIVE-02: answer "2".
    final receipt = await student
        .read(activitiesRepositoryProvider)
        .answer(
          q.id,
          itemId: items.single.id!,
          answer: Answer(options: [items.single.options.first.id!]),
          idempotencyKey: const Uuid().v7(),
        );
    expect(receipt.rev, 1);

    // T-LIVE-04/05: the teacher's chart updates from the throttled stats push.
    final updated = await _until(teacher, course.id, (s) => (s.activities[q.id]?.answeredCount ?? 0) == 1);
    final stats = ActivityStats.fromJson(updated.activities[q.id]!.stats!);
    expect(stats.items.single.optionCounts[items.single.options.first.id], 1);
    expect(stats.items.single.correctCount, 1);
    final responses = await repo.responses(q.id);
    expect(responses.items.single.isCorrect, isTrue);

    // T-LIVE-07: reveal → the student sees the key and their result.
    await repo.patchLive(q.id, revealed: true);
    final revealed = await _until(student, course.id, (s) => s.activities[q.id]?.revealed ?? false);
    final keyed = ActivityItem.fromJson(revealed.activities[q.id]!.items.single);
    expect(keyed.options.first.isCorrect, isTrue);
    final mine = await student.read(activitiesRepositoryProvider).myResponse(q.id);
    expect(mine.results.single.isCorrect, isTrue);

    // T-LIVE-02: stop → settles to D1; the results read the same from there.
    await repo.close(q.id);
    await _until(teacher, course.id, (s) => !s.activities.containsKey(q.id), timeout: const Duration(seconds: 60));
    final settled = await repo.get(q.id);
    expect(settled.status, 'closed');
    final d1 = await repo.stats(q.id);
    expect(d1!.items.single.optionCounts[items.single.options.first.id], 1);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
