import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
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
  const CourseCopyJob({required this.key, required this.title, required this.semester});
  final String key;
  final String title;
  final String semester;
}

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
/// loses the key (a new key would make a second course).
class CourseCopyController extends Notifier<CourseCopyState> {
  CourseCopyController(this.courseId);
  final String courseId;

  /// Bumped whenever a running loop must stop (another account signed in).
  int _generation = 0;

  @override
  CourseCopyState build() {
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    _generation++;
    ref.onDispose(() => _generation++);
    return const CourseCopyState();
  }

  Future<void> start({required String title, required String semester}) =>
      _run(CourseCopyJob(key: const Uuid().v4(), title: title, semester: semester));

  Future<void> resume() async {
    final job = state.job;
    if (job != null) await _run(job);
  }

  /// Forget a finished or interrupted copy.
  void reset() {
    if (!state.running) state = const CourseCopyState();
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
    while (true) {
      try {
        final step = await ref.read(coursesRepositoryProvider).copyCourse(courseId, key: job.key, title: job.title, semester: job.semester);
        if (generation != _generation) return;
        final result = step.result;
        if (result != null) {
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
