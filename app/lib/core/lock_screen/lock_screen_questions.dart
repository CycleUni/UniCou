import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_state.dart';
import '../network/api_client.dart';
import '../network/providers.dart';
import '../push/push_service.dart';
import '../realtime/live_state.dart';
import 'lock_screen_platform.dart';

/// The pilot is off unless the build switches it on: `--dart-define=LOCK_SCREEN_QUESTION=true`.
const lockScreenQuestionEnabled = bool.fromEnvironment('LOCK_SCREEN_QUESTION');

/// Open questions of a course's live state the student still has to answer: those go on the lock screen.
/// Exams keep their own page and rules, peer reviews are no question to answer, a held question takes no answers.
List<LiveActivity> lockScreenWanted(LiveState s) => [
  for (final a in s.activities.values)
    if (a.kind != 'exam' && a.kind != 'peer' && a.isOpen && !a.held && a.mine.isEmpty && a.submissionRev == 0) a,
];

/// Lock-screen "question open" (iOS Live Activity / Android Live Update): shown when a student sees an open question
/// they have not answered, ended when they answer or it closes. The server is told which device shows it, so it can
/// end it there when the question closes while the app is in the background (PUT/DELETE
/// /activities/{aid}/live-activity/{device_token}).
final lockScreenQuestionsProvider = Provider<LockScreenQuestions>((ref) {
  final s = LockScreenQuestions(ref);
  ref.onDispose(s.dispose);
  return s;
});

class LockScreenQuestions {
  LockScreenQuestions(this._ref) {
    _sub = _platform.pushTokens.listen(_onToken);
    _ref.listen<AuthState>(authStateProvider, (prev, next) {
      if (next is SignedOut && prev is! SignedOut) _clear();
    });
  }

  final Ref _ref;
  late final StreamSubscription<({String activityId, String token})> _sub;

  /// Shown on this device, by activity id (ends in server time), and the course each belongs to.
  final _shown = <String, LockScreenQuestion>{};
  final _courseOf = <String, String>{};

  /// The server took these (shown on the device and registered).
  final _registered = <String>{};
  bool? _supported;
  bool _pruned = false;

  /// Calls run one after another, never interleaved.
  Future<void> _queue = Future<void>.value();

  LockScreenPlatform get _platform => _ref.read(lockScreenPlatformProvider);
  ApiClient get _api => _ref.read(apiClientProvider);
  String? get _deviceToken => _ref.read(pushServiceProvider).registeredToken;

  /// What is shown now (tests, diagnostics).
  Iterable<String> get shown => _shown.keys;

  /// Brings the lock screen in line with one course's live state.
  Future<void> sync(String courseId, LiveState state, {required String courseTitle}) {
    final next = _queue.then((_) => _syncNow(courseId, state, courseTitle));
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> _syncNow(String courseId, LiveState state, String courseTitle) async {
    if (!state.synced) return;
    _supported ??= await _platform.supported();
    if (_supported != true) return;
    final want = {
      for (final a in lockScreenWanted(state))
        a.id: LockScreenQuestion(
          activityId: a.id,
          runNo: a.runNo,
          courseTitle: courseTitle,
          title: a.title,
          // Compared in server time: the clock offset moves a few ms with every live message.
          endsAt: a.studentEndsAt,
        ),
    };
    // Leftovers of an earlier run of the app go once. Known pilot limitation: only the first course synced counts, so
    // another course's open question is ended here too (and shown again on that course's next sync).
    if (!_pruned) {
      _pruned = true;
      await _platform.endAllExcept(want.keys.toSet());
    }
    for (final id in [..._shown.keys]) {
      if (_courseOf[id] != courseId) continue;
      final q = want[id];
      if (q == null || q.runNo != _shown[id]!.runNo) await _end(id);
    }
    for (final q in want.values) {
      final old = _shown[q.activityId];
      if (old != null && old.endsAt == q.endsAt) continue;
      // New, or the teacher changed the timer: show (again) with the current end.
      // Kept in [_shown] even when the device did not show it, so it is not tried again on every state change.
      _shown[q.activityId] = q;
      _courseOf[q.activityId] = courseId;
      if (await _platform.show(q.onDevice(state.offsetMs)) && !_registered.contains(q.activityId) && await _register(q)) {
        _registered.add(q.activityId);
      }
    }
  }

  /// Queued: a sync still running must not add back what it found before the sign-out.
  void _clear() {
    _queue = _queue
        .then((_) {
          _shown.clear();
          _courseOf.clear();
          _registered.clear();
          return _platform.endAllExcept(const {});
        })
        .then<void>((_) {}, onError: (Object _) {});
  }

  Future<void> _end(String activityId) async {
    _shown.remove(activityId);
    _courseOf.remove(activityId);
    _registered.remove(activityId);
    await _platform.end(activityId);
    final token = _deviceToken;
    if (token == null) return;
    try {
      await _api.dio.delete<void>('/activities/$activityId/live-activity/$token');
    } on Object {
      // Best effort: the server drops the row when the question closes.
    }
  }

  /// Whether the server took it (if not, it is tried again the next time it is shown, or when its iOS token comes).
  Future<bool> _register(LockScreenQuestion q, {String? apnsToken}) async {
    // Without a push token the server cannot end it: it ends here when the app sees the close. Else Android drops it a minute
    // after its end, but iOS leaves it at 0:00 (a stale date ends nothing) until the app syncs again, or for 8 hours.
    final token = _deviceToken;
    if (token == null) return false;
    try {
      await _api.dio.put<void>('/activities/${q.activityId}/live-activity/$token', data: {'run_no': q.runNo, 'apns_token': ?apnsToken});
      return true;
    } on Object catch (e) {
      debugPrint('lock screen question not registered (${ApiClient.errorOf(e).code})');
      return false;
    }
  }

  void _onToken(({String activityId, String token}) t) {
    _queue = _queue
        .then((_) async {
          // Looked up when its turn comes: it may have ended (and been removed on the server) in the meantime. A token
          // means it is shown, so this also registers one whose first registration the server did not take.
          final q = _shown[t.activityId];
          if (q != null && await _register(q, apnsToken: t.token)) _registered.add(t.activityId);
        })
        .then<void>((_) {}, onError: (Object _) {});
  }

  void dispose() {
    unawaited(_sub.cancel());
  }
}
