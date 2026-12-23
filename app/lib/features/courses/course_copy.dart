import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/local_store.dart';
import '../home/home_repository.dart';
import 'courses_repository.dart';

/// The new course of a finished whole-course copy (SDD §22.34).
class CourseCopyResult {
  const CourseCopyResult({
    required this.courseId,
    required this.title,
    this.folders = 0,
    this.activities = 0,
    this.assignments = 0,
    this.files = 0,
    this.filesMissing = 0,
    this.sebNotCopied = 0,
  });

  factory CourseCopyResult.fromJson(Map<String, dynamic> j) {
    final course = Map<String, dynamic>.from(j['course'] as Map);
    final copied = Map<String, dynamic>.from(j['copied'] as Map? ?? const {});
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    return CourseCopyResult(
      courseId: course['id'] as String,
      title: course['title'] as String? ?? '',
      folders: n(copied['folders']),
      activities: n(copied['activities']),
      assignments: n(copied['assignments']),
      files: n(copied['files']),
      filesMissing: n(copied['files_missing']),
      sebNotCopied: n(j['seb_not_copied']),
    );
  }

  final String courseId;
  final String title;
  final int folders;
  final int activities;
  final int assignments;
  final int files;

  /// Files whose source object is gone: left out of the new course.
  final int filesMissing;

  /// Activities whose Safe Exam Browser / Take a Test / browser-check settings must be set up again.
  final int sebNotCopied;
}

/// One answer of `POST /courses/{cid}/copy`: finished ([result]), or still copying files (202).
class CourseCopyStep {
  const CourseCopyStep({this.result, this.filesDone = 0, this.filesTotal = 0});

  factory CourseCopyStep.fromJson(Map<String, dynamic> j) => j['status'] == 'done'
      ? CourseCopyStep(result: CourseCopyResult.fromJson(j))
      : CourseCopyStep(filesDone: (j['files_done'] as num?)?.toInt() ?? 0, filesTotal: (j['files_total'] as num?)?.toInt() ?? 0);

  final CourseCopyResult? result;
  final int filesDone;
  final int filesTotal;
}

/// What is being copied. The key and the body stay the same for every resend, so there is only ever one new course.
class CourseCopyJob {
  const CourseCopyJob({required this.key, required this.title, this.dates = const {}, required this.startedAt});
  final String key;
  final String title;

  /// The request fields of the new course's dates (CourseDates.toBody); empty = the current term.
  final Map<String, Object?> dates;

  /// Epoch ms of the first try.
  final int startedAt;
}

/// How long the server remembers a key (POLICY.IDEMPOTENCY_TTL): after that the same key would start a new copy.
const courseCopyKeyLife = Duration(hours: 24);

/// The unfinished copy of a course, kept across reloads (shared_preferences: localStorage on web), per account.
/// Storage that cannot be used only means the copy cannot be picked up again.
class CourseCopyStore {
  const CourseCopyStore();

  static StoreKey keyOf(String userId, String courseId) =>
      StoreKey.user(userId, 'course_copy.$courseId', legacy: ['course_copy:$userId:$courseId']);

  Future<CourseCopyJob?> load(String userId, String courseId) async {
    try {
      final raw = await const LocalStore().getString(keyOf(userId, courseId));
      if (raw == null) return null;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final startedAt = j['started_at'] as int;
      if (DateTime.now().millisecondsSinceEpoch - startedAt >= courseCopyKeyLife.inMilliseconds) {
        await clear(userId, courseId);
        return null;
      }
      // A copy stored before SDD §22.75 has only its semester.
      final semester = j['semester'] as String? ?? '';
      final dates = j['dates'] is Map ? Map<String, Object?>.from(j['dates'] as Map) : {if (semester.isNotEmpty) 'semester': semester};
      return CourseCopyJob(key: j['key'] as String, title: j['title'] as String, dates: dates, startedAt: startedAt);
    } on Object {
      return null;
    }
  }

  Future<void> save(String userId, String courseId, CourseCopyJob job) async {
    try {
      final value = jsonEncode({'key': job.key, 'title': job.title, 'dates': job.dates, 'started_at': job.startedAt});
      await const LocalStore().setString(keyOf(userId, courseId), value);
    } on Object {
      // See above.
    }
  }

  Future<void> clear(String userId, String courseId) async {
    try {
      await const LocalStore().remove(keyOf(userId, courseId));
    } on Object {
      // See above.
    }
  }
}

final courseCopyStoreProvider = Provider<CourseCopyStore>((_) => const CourseCopyStore());

/// Nothing started ([job] and [result] null; [error] = why the last try was refused), copying ([running]),
/// interrupted ([job] kept, can be resumed) or finished ([result]).
class CourseCopyState {
  const CourseCopyState({this.job, this.running = false, this.filesDone = 0, this.filesTotal = 0, this.error, this.result});
  final CourseCopyJob? job;
  final bool running;
  final int filesDone;
  final int filesTotal;
  final Object? error;
  final CourseCopyResult? result;
}

/// Waits between automatic resends after a timeout, network error or server error.
const _retryDelays = [Duration(seconds: 2), Duration(seconds: 5), Duration(seconds: 10)];

/// 202 answers in a row without another file done before giving the teacher the retry button.
const _maxStalled = 5;

/// Runs the copy of one course. It lives outside the dialog, so closing the dialog neither stops the copy nor
/// loses the key (a new key would make a second course). The key is also stored until the copy is finished,
/// refused or given up, so after a reload it shows as interrupted and resumes as the same copy.
class CourseCopyController extends Notifier<CourseCopyState> {
  CourseCopyController(this.courseId);
  final String courseId;

  /// Bumped whenever a running loop must stop (another account signed in).
  int _generation = 0;

  String? _userId;
  Future<void> _restored = Future.value();

  @override
  CourseCopyState build() {
    _userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    final generation = ++_generation;
    ref.onDispose(() => _generation++);
    _restored = _restore(generation);
    return const CourseCopyState();
  }

  Future<void> _restore(int generation) async {
    final userId = _userId;
    if (userId == null) return;
    final job = await ref.read(courseCopyStoreProvider).load(userId, courseId);
    if (job != null && generation == _generation) state = CourseCopyState(job: job);
  }

  /// Starting the same copy as an unfinished one goes on with its key.
  Future<void> start({required String title, Map<String, Object?> dates = const {}}) async {
    await _restored;
    final old = state.job;
    await _run(
      old != null && old.title == title && mapEquals(old.dates, dates)
          ? old
          : CourseCopyJob(key: const Uuid().v4(), title: title, dates: dates, startedAt: DateTime.now().millisecondsSinceEpoch),
    );
  }

  Future<void> resume() async {
    final job = state.job;
    if (job != null) await _run(job);
  }

  /// Forget a finished or interrupted copy.
  void reset() {
    if (state.running) return;
    unawaited(_forget());
    state = const CourseCopyState();
  }

  Future<void> _forget() async {
    final userId = _userId;
    if (userId != null) await ref.read(courseCopyStoreProvider).clear(userId, courseId);
  }

  Future<void> _run(CourseCopyJob job) async {
    if (state.running) return;
    final generation = ++_generation;
    var done = identical(state.job, job) ? state.filesDone : 0;
    var total = identical(state.job, job) ? state.filesTotal : 0;
    void show({bool running = true, Object? error}) =>
        state = CourseCopyState(job: job, running: running, filesDone: done, filesTotal: total, error: error);
    show();
    var failures = 0;
    var stalled = 0;
    // Before the first request: the server may make the course even if its answer never arrives.
    final userId = _userId;
    if (userId != null) await ref.read(courseCopyStoreProvider).save(userId, courseId, job);
    if (generation != _generation) return;
    while (true) {
      try {
        final step = await ref.read(coursesRepositoryProvider).copyCourse(courseId, key: job.key, title: job.title, dates: job.dates);
        if (generation != _generation) return;
        final result = step.result;
        if (result != null) {
          unawaited(_forget());
          state = CourseCopyState(result: result);
          ref
            ..invalidate(coursesProvider)
            ..invalidate(homeProvider);
          return;
        }
        failures = 0;
        stalled = step.filesDone > done ? 0 : stalled + 1;
        done = step.filesDone;
        total = step.filesTotal;
        if (stalled >= _maxStalled) return show(running: false);
        show();
      } on Object catch (e) {
        if (generation != _generation) return;
        // A refusal (validation, permission, …) creates nothing: back to the form.
        if (!_outcomeUnknown(e)) {
          unawaited(_forget());
          state = CourseCopyState(error: e);
          return;
        }
        if (failures >= _retryDelays.length) return show(running: false, error: e);
        final wait = (e is AppError ? e.retryAfter : null) ?? _retryDelays[failures];
        failures++;
        await Future<void>.delayed(wait);
        if (generation != _generation) return;
      }
    }
  }

  static bool _outcomeUnknown(Object e) {
    if (e is! AppError) return true;
    final status = e.status;
    return status == null || status >= 500 || status == 429 || status == 401;
  }
}

final courseCopyProvider = NotifierProvider.family<CourseCopyController, CourseCopyState, String>(CourseCopyController.new);
