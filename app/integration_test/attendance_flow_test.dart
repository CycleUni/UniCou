// M2-F05: teacher opens attendance → student checks in → the teacher's live state updates → settle.
//
// Runs against a real local API (`npm run dev` in the backend, after `node scripts/seed-local.mjs`):
//
//   flutter test integration_test/attendance_flow_test.dart -d flutter-tester
//
// It drives the App's own client stack (ApiClient, LiveController / LiveSocket over a real WebSocket,
// AttendanceRepository) on the Dart VM with the `native` client kind. The plan's `-d chrome` variant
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
import 'package:unicou_app/features/attendance/attendance_repository.dart';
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

  test('teacher opens → student checks in → teacher sees it live → settles to D1', () async {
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

    // A fresh course with the student in it.
    final course = await teacher.read(coursesRepositoryProvider).create(title: 'IT ${DateTime.now().toIso8601String()}');
    await teacher.read(rosterRepositoryProvider).add(course.id, email: studentEmail);

    // Keep both live providers alive for the whole flow (they are autoDispose: a page watching them in
    // the app plays this role).
    final keepTeacher = teacher.listen(liveProvider(course.id), (_, _) {});
    final keepStudent = student.listen(liveProvider(course.id), (_, _) {});
    addTearDown(keepTeacher.close);
    addTearDown(keepStudent.close);

    // Both sides connect their live socket and receive a snapshot.
    await _until(teacher, course.id, (s) => s.status == LiveStatus.open && s.synced);
    await _until(student, course.id, (s) => s.status == LiveStatus.open && s.synced);

    final sheet = await teacher.read(attendanceRepositoryProvider).create(course.id, mode: 'quick', onTimeMin: 3, lateMin: 5);
    final opened = await _until(student, course.id, (s) => s.attendance[sheet.id]?.isOpen ?? false);
    expect(opened.attendance[sheet.id]!.mode, 'quick');

    final result = await student
        .read(attendanceRepositoryProvider)
        .checkIn(sheet.id, idempotencyKey: const Uuid().v7(), deviceId: student.read(deviceIdProvider));
    expect(result.status, 'on_time');

    final updated = await _until(teacher, course.id, (s) => (s.attendance[sheet.id]?.counts?['on_time'] ?? 0) == 1);
    expect(updated.lastChange?.status, 'on_time');

    await teacher.read(attendanceRepositoryProvider).close(sheet.id);
    // closing → grace → flush → closed: the DO pushes attendance.settled to staff.
    await _until(teacher, course.id, (s) => !s.attendance.containsKey(sheet.id), timeout: const Duration(seconds: 60));
    final records = await teacher.read(attendanceRepositoryProvider).records(sheet.id);
    expect(records.phase, 'closed');
    expect(records.items.single.status, 'on_time');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
