import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/network/retry_policy.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import '../attendance/attendance_models.dart';
import '../attendance/attendance_repository.dart';
import '../attendance/check_in_page.dart' show onlineProvider;
import '../exam/exam_draft_store.dart';
import '../home/home_repository.dart' show homeProvider;
import '../peer/peer_repository.dart';
import 'pending_send.dart';

export 'pending_send.dart';

/// Waits between background resends, plus jitter (the last one repeats: what a student handed in is never given up,
/// also with the app hidden or idle). Offline they pause until the connection is back.
const outboxRetryDelays = [
  Duration(seconds: 5),
  Duration(seconds: 10),
  Duration(seconds: 20),
  Duration(seconds: 30),
  Duration(seconds: 60),
];

/// A rotating attendance code is only worth resending this long (POLICY.ATT_CODE_STEP + ATT_CODE_GRACE_MS, SDD §10.11).
/// Past it the server would count a failed code against the student.
const outboxCodeLifetime = Duration(seconds: 15);

/// Why a coded check-in was given up on (not a server code).
const outboxCodeExpired = 'outbox.codeExpired';

/// Exams, SDD §22.70: turned away, but the server's draft or a hand-in of before counts. Nothing is missing in it
/// ([outboxSavedAll]), or the last changes are ([outboxSavedOnly]).
const outboxSavedAll = 'outbox.savedAll';
const outboxSavedOnly = 'outbox.savedOnly';

/// Too late, or handed in already: what a hand-in gets that came after the end or after another device's.
const _overCodes = {'live.errTimeUp', 'live.errClosed'};

/// The server forgets an Idempotency-Key after this (POLICY.IDEMPOTENCY_TTL): nothing older is sent again.
const outboxMaxAge = Duration(hours: 24);

/// Hand-ins, answers and check-ins that have not reached the server (SDD §22.47), by activity / sheet id. Written
/// down before the first request; what the page could not get through is resent when the connection is back, the
/// app is resumed or started again, and on a backoff timer. The server alone decides whether a late one counts.
class Outbox extends Notifier<Map<String, OutboxEntry>> {
  final Set<String> _inFlight = {};
  Timer? _timer;
  int _round = 0;

  /// The longest wait the server asked for in this round (`Retry-After`).
  Duration? _asked;
  String? _userId;

  OutboxStore get _store => ref.read(outboxStoreProvider);

  @override
  Map<String, OutboxEntry> build() {
    final userId = _userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    _inFlight.clear();
    _round = 0;
    _asked = null;
    ref.listen<AsyncValue<bool>>(onlineProvider, (prev, next) {
      if (next.value == true && prev?.value == false) _now();
    });
    final lifecycle = AppLifecycleListener(onResume: _now);
    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
      lifecycle.dispose();
    });
    if (userId != null) scheduleMicrotask(() => _restore(userId));
    return const {};
  }

  Future<void> _restore(String userId) async {
    if (!ref.mounted || _userId != userId) return;
    // Noted while they are signed in: the exam-ended page asks after the sign-out whose entries to read.
    ref.read(sendReceiptsProvider.notifier).own(userId);
    final saved = await _store.all(userId: userId);
    if (!ref.mounted || _userId != userId) return;
    state = {
      for (final e in saved)
        if (e.send.userId == userId) e.send.targetId: e,
      ...state,
    };
    await flush();
  }

  /// Sends [s] now, retrying network / 5xx failures after [retryDelays]. Returns the server's answer, or null
  /// when it could not be reached: the entry then stays and is resent in the background. A refusal is thrown.
  Future<Object?> send(PendingSend s, {required List<Duration> retryDelays}) async {
    final id = s.targetId;
    _inFlight.add(id);
    try {
      await _put(OutboxEntry(s, SendState.waiting, queued: false));
      for (var attempt = 0; ; attempt++) {
        try {
          // Withdrawn while it was being written down or waiting to be retried. No await between this and the post.
          if (!_current(s)) return null;
          final receipt = await _post(s);
          await _delivered(s, null);
          return receipt;
        } on AppError catch (e) {
          // Handing itself in at the end of the time, with nobody left to press again: turned away for the moment only, it
          // waits here like one that got no answer.
          if (s.auto && _later(e)) {
            _asked = e.retryAfter;
            break;
          }
          // Nobody pressed, so an error would say nothing: what counts instead is asked for and said.
          if (s.kind == SendKind.exam && s.auto && _current(s) && (_overCodes.contains(e.code) || e.code == 'live.errAlreadyAnswered')) {
            await _put(OutboxEntry(s, SendState.sending));
            await _refused(s, e);
            _arm();
            return null;
          }
          if (!_unreachable(e)) {
            ref.read(sendReceiptsProvider.notifier).keep(OutboxEntry(s, SendState.refused, errorCode: e.code));
            await _forget(s);
            rethrow;
          }
          if (attempt >= retryDelays.length) break;
          await Future<void>.delayed(withJitter(retryDelays[attempt]));
        } on Object {
          await _forget(s);
          rethrow;
        }
      }
      if (_current(s)) {
        final waiting = OutboxEntry(s, SendState.waiting);
        await _put(waiting);
        ref.read(sendReceiptsProvider.notifier).keep(waiting);
        _arm();
      }
      return null;
    } finally {
      _inFlight.remove(id);
    }
  }

  /// The student changed the answer (or read the outcome): what was written down is not sent any more.
  Future<void> discard(String targetId) async {
    final uid = _userId;
    if (!state.containsKey(targetId) && await _store.load(targetId, userId: uid) == null) return;
    if (!ref.mounted) return;
    ref.read(sendReceiptsProvider.notifier).forget(targetId);
    state = {...state}..remove(targetId);
    await _store.remove(targetId, userId: uid);
  }

  /// Resends everything that is waiting.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    _asked = null;
    for (final e in state.values.toList()) {
      if (!ref.mounted) return;
      if (e.pending && !_inFlight.contains(e.send.targetId)) await _resend(e.send);
    }
    _arm();
  }

  void _now() {
    _round = 0;
    unawaited(flush());
  }

  void _arm() {
    if (!ref.mounted || _timer != null || !state.values.any((e) => e.pending && e.queued)) return;
    // Offline: nothing would get through; [onlineProvider] sends at once when the connection is back.
    if (ref.read(onlineProvider).value == false) return;
    final asked = _asked;
    final planned = outboxRetryDelays[math.min(_round, outboxRetryDelays.length - 1)];
    final wait = asked != null && asked > planned ? asked : planned;
    _timer = Timer(withJitter(wait), () {
      _timer = null;
      _round++;
      unawaited(flush());
    });
  }

  Future<void> _resend(PendingSend s) async {
    if (!_current(s)) return;
    _inFlight.add(s.targetId);
    try {
      await _put(OutboxEntry(s, SendState.sending));
      if (!await _stillWanted(s)) return;
      // The student may have changed the answer meanwhile. No await between this and the post.
      if (!_current(s)) return;
      final receipt = await _post(s);
      await _delivered(s, receipt);
    } on AppError catch (e) {
      if (_unreachable(e) || _later(e)) {
        final asked = e.retryAfter;
        if (asked != null && asked > (_asked ?? Duration.zero)) _asked = asked;
        await _wait(s);
      } else {
        await _refused(s, e);
      }
    } on Object {
      await _wait(s);
    } finally {
      _inFlight.remove(s.targetId);
    }
  }

  /// Asks the server before a resend; false when the entry was settled instead. Throws like a request.
  Future<bool> _stillWanted(PendingSend s) async {
    final age = DateTime.now().millisecondsSinceEpoch - s.savedAt;
    if (s.kind == SendKind.checkIn) {
      if (s.code == null && age < outboxMaxAge.inMilliseconds) return true;
      final (:listed, :mine) = await _myCheckIn(s);
      if (mine != null) {
        await _delivered(s, mine);
        return false;
      }
      if (s.code != null && age < outboxCodeLifetime.inMilliseconds) return true;
      await _settle(s, SendState.refused, errorCode: s.code != null ? outboxCodeExpired : 'attendance.errClosed', verified: listed);
      return false;
    }
    final repo = ref.read(activitiesRepositoryProvider);
    if (s.kind == SendKind.peer) {
      // No my-response to compare a rating against: only the run and the age can settle it here; whether the
      // target is still open is the server's call when the rating arrives.
      if (age >= outboxMaxAge.inMilliseconds) {
        await _settle(s, SendState.refused, errorCode: 'live.errTimeUp', verified: true);
        return false;
      }
      final a = await repo.get(s.peerActivityId ?? s.targetId);
      if (a.runNo != s.runNo) {
        await _settle(s, SendState.reset);
        return false;
      }
      return true;
    }
    final mine = await repo.myResponse(s.targetId);
    if (mine.runNo != s.runNo) {
      await _settle(s, SendState.reset);
      return false;
    }
    // A second vote is always sent: its Idempotency-Key keeps a vote that did arrive from counting twice.
    if (!s.secondVote && _recorded(s, mine)) {
      await _delivered(s, null);
      return false;
    }
    final exam = s.kind == SendKind.exam ? await repo.get(s.targetId) : null;
    // Answered again since (another device, a group mate): the older answer must not replace it. An exam is the server's to
    // decide: the other hand-in may have been one by itself, which gives way to this one.
    if (exam == null && _newer(s, mine)) {
      await _forget(s);
      return false;
    }
    if (age >= outboxMaxAge.inMilliseconds) {
      await _settle(s, SendState.refused, errorCode: _verdict(s, mine, 'live.errTimeUp'), verified: true);
      return false;
    }
    if (exam != null) {
      if (exam.runNo != s.runNo) {
        await _settle(s, SendState.reset);
        return false;
      }
      if (_reopened(s, exam)) {
        await _settle(s, SendState.reopened);
        return false;
      }
    }
    return true;
  }

  /// T-EXAM-14: whether sending the old paper would use up time given since the press. A make-up is a new sitting,
  /// so nothing goes into it. Extra time only holds back a paper the countdown handed in: one the student handed in
  /// themselves is sent. (The student copy reads `open` only while it is open to them.)
  static bool _reopened(PendingSend s, Activity a) {
    final window = a.myWindow;
    if (window?.pending ?? false) return true;
    if (a.status != 'open') return false;
    final endsNow = window != null ? a.myEndsAt : a.endsAt;
    final pressedEnd = s.endsAt;
    final later = pressedEnd != null && (endsNow == null || endsNow > pressedEnd + 1000);
    if (window?.state == 'makeup') return later || pressedEnd == null;
    return later && s.auto;
  }

  /// The server said no. It may still have an earlier try (its Idempotency-Key record goes once the results are
  /// stored), so look before telling the student.
  Future<void> _refused(PendingSend s, AppError e) async {
    if (s.kind == SendKind.peer) {
      // Nothing to ask the server: an earlier try may still have arrived, so this stays unverified.
      await _settle(s, SendState.refused, errorCode: e.code, verified: e.code == 'live.errAlreadyAnswered');
      return;
    }
    var verified = false, unknown = false;
    var code = e.code;
    try {
      if (s.kind == SendKind.checkIn) {
        final (:listed, :mine) = await _myCheckIn(s);
        if (mine != null) return await _delivered(s, mine);
        // A sheet that has left the live channel cannot be asked about.
        verified = listed;
      } else {
        final mine = await ref.read(activitiesRepositoryProvider).myResponse(s.targetId);
        if (mine.runNo == s.runNo && _recorded(s, mine)) return await _delivered(s, null);
        // A paper is in, but this exam does not say what is in it: whether it is this one cannot be told.
        unknown =
            s.kind == SendKind.exam &&
            mine.runNo == s.runNo &&
            mine.review == 'score' &&
            (mine.submission?.handedIn ?? false) &&
            !_nothingUnsent(s);
        if (mine.runNo == s.runNo && !unknown) code = _verdict(s, mine, code);
        verified = !unknown;
      }
    } on AppError catch (check) {
      if (_unreachable(check)) return _wait(s);
    } on Object {
      // Cannot tell: say so.
    }
    await _settle(s, SendState.refused, errorCode: code, verified: verified, paperIn: unknown);
  }

  /// What is said of a hand-in turned away with [code], given my answers as the server has them: a paper is there after
  /// all, handed in by another device or made of its draft; or will be, when only my own time is over and the draft is
  /// settled with the class.
  static String _verdict(PendingSend s, MyResponse mine, String code) {
    final sub = mine.submission;
    if (s.kind != SendKind.exam || sub == null) return code;
    if (!sub.handedIn && !_overCodes.contains(code)) return code;
    return _nothingUnsent(s) ? outboxSavedAll : outboxSavedOnly;
  }

  /// Handed in by itself with nothing the server's draft lacked: whatever became of that draft is this paper.
  static bool _nothingUnsent(PendingSend s) => s.fromDraft || (s.auto && s.answers.isEmpty && s.changed == null);

  Future<Object> _post(PendingSend s) async {
    if (s.kind == SendKind.checkIn) {
      return ref
          .read(attendanceRepositoryProvider)
          .checkIn(s.targetId, idempotencyKey: s.key, deviceId: s.deviceId, position: s.position, code: s.code);
    }
    if (s.kind == SendKind.peer) {
      return ref
          .read(peerRepositoryProvider)
          .review(
            s.peerActivityId ?? s.targetId,
            targetGroupId: s.peerTargetGroupId,
            targetUserId: s.peerTargetUserId,
            scores: s.peerScores,
            idempotencyKey: s.key,
          );
    }
    final repo = ref.read(activitiesRepositoryProvider);
    if (s.kind == SendKind.answer) {
      final a = s.answers.entries.single;
      return repo.answer(s.targetId, itemId: a.key, answer: a.value, confidence: s.confidence, reason: s.reason, idempotencyKey: s.key);
    }
    return repo.submitSet(s.targetId, answers: s.answers, fromDraft: s.fromDraft, changed: s.changed, idempotencyKey: s.key);
  }

  /// Whether the live channel still lists the sheet, and my check-in on it as the server has it.
  Future<({bool listed, CheckInResult? mine})> _myCheckIn(PendingSend s) => apiCall(() async {
    final res = await ref.read(apiClientProvider).dio.get<Map<String, dynamic>>('/courses/${s.courseId}/live');
    for (final a in (res.data?['attendance'] as List<dynamic>? ?? const [])) {
      final sheet = LiveAttendance.fromJson(Map<String, dynamic>.from(a as Map));
      final mine = sheet.mine;
      if (sheet.id != s.targetId) continue;
      return (
        listed: true,
        mine: mine != null && mine.checkedIn
            ? CheckInResult(status: mine.status, checkedInAt: mine.checkedInAt, gpsFlag: mine.gpsFlag)
            : null,
      );
    }
    return (listed: false, mine: null);
  });

  static bool _recorded(PendingSend s, MyResponse mine) {
    if (s.kind == SendKind.exam) {
      final sub = mine.submission;
      if (sub == null || !sub.handedIn) return false;
      if (_nothingUnsent(s)) return true;
      // Pressed on a blank paper: there is nothing to compare but when it was handed in.
      if (s.answers.isEmpty && s.changed == null) return (sub.submittedAt ?? 0) >= s.pressedAt - 60000;
    }
    String? told(Answer? a) => a == null ? null : jsonEncode(a.toJson());
    final theirs = {for (final r in mine.results) r.itemId: told(r.answer)};
    if (s.changed case final changed?) return changed.every((id) => theirs[id] == told(s.answers[id]));
    return s.answers.entries.every((e) => theirs[e.key] == told(e.value));
  }

  static bool _newer(PendingSend s, MyResponse mine) {
    final after = s.pressedAt + 2000;
    return mine.results.any((r) => s.answers.containsKey(r.itemId) && r.submittedAt > after);
  }

  static bool _unreachable(AppError e) => e.isUnavailable || (e.status ?? 0) >= 500;

  /// Not a verdict on the answer: rate limited, signed out for the moment, or the app needs an update first.
  static bool _later(AppError e) => e.isThrottled || e.isUnauthorized || e.code == appUpdateRequiredCode;

  /// Still the entry for this target (not discarded or replaced while a request was out).
  bool _current(PendingSend s) => ref.mounted && state[s.targetId]?.send.key == s.key;

  Future<void> _put(OutboxEntry e) async {
    if (!ref.mounted) return;
    state = {...state, e.send.targetId: e};
    await _store.save(e);
  }

  Future<void> _wait(PendingSend s) async {
    if (_current(s)) {
      final waiting = OutboxEntry(s, SendState.waiting);
      await _put(waiting);
      ref.read(sendReceiptsProvider.notifier).keep(waiting);
    }
  }

  Future<void> _forget(PendingSend s) async {
    if (!_current(s)) return;
    state = {...state}..remove(s.targetId);
    await _store.remove(s.targetId, userId: s.userId);
  }

  /// The server has it. The draft goes; a background delivery also stays in memory so the student is told.
  Future<void> _delivered(PendingSend s, Object? receipt) async {
    if (!ref.mounted) return;
    final drafts = ref.read(examDraftStoreProvider);
    ref.read(sendReceiptsProvider.notifier).keep(OutboxEntry(s, SendState.delivered, receipt: receipt));
    if (_current(s)) {
      if (state[s.targetId]!.queued) {
        final kept = s.kind == SendKind.exam ? s.scrubbed(keepAnswers: false) : s;
        state = {...state, s.targetId: OutboxEntry(kept, SendState.delivered, receipt: receipt)};
      } else {
        state = {...state}..remove(s.targetId);
      }
      await _store.remove(s.targetId, userId: s.userId);
      if (s.kind != SendKind.checkIn && s.kind != SendKind.peer) await drafts.clear(s.userId, s.targetId);
    }
    // A course page that is open learns of its check-in at once (no event carries it back).
    // (The replacement the deprecation names, `provider.exist`, is not in this Riverpod version.)
    // ignore: deprecated_member_use
    if (receipt is CheckInResult && ref.mounted && ref.exists(liveProvider(s.courseId))) {
      ref
          .read(liveProvider(s.courseId).notifier)
          .recordMyCheckIn(s.targetId, MyCheckIn(status: receipt.status, checkedInAt: receipt.checkedInAt, gpsFlag: receipt.gpsFlag));
    }
    // Home shows this row as done at once (no request), without starting a Home read if none exists.
    final homeKind = switch (s.kind) {
      SendKind.checkIn => 'attendance',
      SendKind.answer || SendKind.set || SendKind.exam => 'activity',
      SendKind.peer => null,
    };
    // ignore: deprecated_member_use
    if (homeKind != null && ref.mounted && s.userId == _userId && ref.exists(homeProvider)) {
      ref.read(homeProvider.notifier).markLiveDone(kind: homeKind, id: s.targetId);
    }
  }

  /// [paperIn]: the server has a paper of this student, so what was to be sent is not kept here ([outboxSavedAll] and
  /// [outboxSavedOnly] say as much).
  Future<void> _settle(PendingSend s, SendState to, {String? errorCode, bool verified = false, bool paperIn = false}) async {
    if (_current(s)) {
      final saved = paperIn || errorCode == outboxSavedAll || errorCode == outboxSavedOnly;
      final settled = OutboxEntry(
        s.scrubbed(keepAnswers: !saved),
        to,
        errorCode: errorCode,
        verified: verified,
      );
      await _put(settled);
      ref.read(sendReceiptsProvider.notifier).keep(settled);
    }
  }
}

final outboxProvider = NotifierProvider<Outbox, Map<String, OutboxEntry>>(Outbox.new);

/// The last settled (or waiting) outcome per target, kept in memory past sign-out so a page that can no longer
/// read the outbox — the SEB exam-ended page — can still say whether the hand-in arrived. Answers are not kept:
/// only the kind, state and refusal reason a notice needs.
class SendReceipts extends Notifier<Map<String, OutboxEntry>> {
  String? _owner;

  /// Who was last signed in here, also after they signed out. Null when nobody has been since the app started.
  String? get owner => _owner;

  /// [userId] is signed in: another user's receipts go.
  void own(String userId) {
    if (_owner != null && _owner != userId) state = const {};
    _owner = userId;
  }

  @override
  Map<String, OutboxEntry> build() {
    final current = ref.read(authStateProvider);
    if (current is SignedIn) _owner = current.userId;
    ref.listen<AuthState>(authStateProvider, (prev, next) {
      // Keep receipts across SignedOut (SEB ExamEndedPage), but clear immediately if another user signs in.
      if (next is SignedIn) own(next.userId);
    });
    return const {};
  }

  void keep(OutboxEntry e) {
    final s = e.send;
    _owner ??= s.userId;
    state = {
      ...state,
      s.targetId: OutboxEntry(
        PendingSend(kind: s.kind, targetId: s.targetId, courseId: s.courseId, userId: s.userId, key: s.key, pressedAt: s.pressedAt),
        e.state,
        errorCode: e.errorCode,
        verified: e.verified,
        receipt: e.receipt,
      ),
    };
  }

  void forget(String targetId) {
    if (state.containsKey(targetId)) state = {...state}..remove(targetId);
  }
}

final sendReceiptsProvider = NotifierProvider<SendReceipts, Map<String, OutboxEntry>>(SendReceipts.new);
