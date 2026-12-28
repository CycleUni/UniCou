import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/network/api_client.dart';
import '../activities/activity_models.dart' show Answer;
import 'exam_draft_store.dart';

/// Where the local backup of a paper stands (the answer bar shows it).
@immutable
class DraftStatus {
  const DraftStatus({this.savedAt, this.failed = false});

  /// When the draft last reached this device's storage (ms since epoch); null until the first save.
  final int? savedAt;

  /// The last save failed: the answers are not backed up on this device (the student is told).
  final bool failed;

  @override
  bool operator ==(Object other) => other is DraftStatus && other.savedAt == savedAt && other.failed == failed;

  @override
  int get hashCode => Object.hash(savedAt, failed);
}

/// One paper's draft, shared by the exam view and the live question set view (SDD §16.8):
///
/// - [changed] waits [debounce] after the last keystroke, then writes the whole draft once (not on every key);
/// - [flush] writes now: before a hand-in, when the page is left ([dispose]) and when the app goes to the
///   background, so a debounce never costs an answer;
/// - every write says whether it worked ([status]); a failure is shown, never swallowed;
/// - with an [upload] (exams only) the draft also goes to the server [uploadEvery] after the last time, on [syncRemote]
///   (a question change) if that long has passed, at once shortly before the time ends ([syncNow]), and once more when the
///   page is left or the app goes to the background, best effort: a failure or a slow server changes nothing for the student.
///
/// Drafts are keyed by user id + activity id. [snapshot] reads the paper as it is *now* (null: nothing to save yet).
class DraftController with WidgetsBindingObserver {
  DraftController({
    required this.store,
    required this.userId,
    required this.activityId,
    required this.snapshot,
    this.upload,
    this.onNewer,
    this.mayUploadLeft,
    this._held = false,
    this.debounce = const Duration(milliseconds: 400),
    this.uploadEvery = const Duration(seconds: 60),
    this.retryEvery = const Duration(seconds: 24),
    int Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    WidgetsBinding.instance.addObserver(this);
  }

  final ExamDraftStore store;
  final String userId;
  final String activityId;
  final ExamDraft? Function() snapshot;

  /// Sends the draft to the server (exams); [seq] orders requests so a late one never replaces a newer draft.
  /// [ExamDraft.seq] is the server's draft it goes on from. Null: nothing was sent.
  final Future<ExamDraftSaved?> Function(ExamDraft draft, int seq)? upload;

  /// The server holds a draft of another device and took nothing: the paper is to be merged with it ([took], [merged]).
  final void Function(ExamServerDraft newer)? onNewer;

  /// Whether what a page that is gone left unsent may still go out: not once the account or the App went with the page.
  final bool Function()? mayUploadLeft;
  final Duration debounce;

  /// Each upload is a request to the Worker and to the exam's Durable Object, for every student who writes: once a minute, and
  /// the monitor's beat goes along ([turn]).
  final Duration uploadEvery;

  /// The interval while uploads fail ([_tick] leaves out more and more of them).
  final Duration retryEvery;
  final int Function() _clock;

  /// What the answer bar shows.
  final ValueNotifier<DraftStatus> status = ValueNotifier(const DraftStatus());

  Timer? _debounce;
  Timer? _uploadTimer;
  bool _dirty = false;

  /// Only where the student is changed, no answer: [status] keeps the time the answers were saved.
  bool _placeOnly = true;
  bool _remoteDirty = false;
  bool _uploading = false;

  /// Failed uploads in a row, and how many ticks to leave out because of them.
  int _failures = 0;
  int _skip = 0;
  bool _disposed = false;
  int _lastSeq = 0;
  int? _lastRemoteSentAt;

  /// The last request that went out, whatever became of it; [syncNow] keeps [_nowEvery] from it.
  int? _lastTryAt;
  static const _nowEvery = Duration(seconds: 5);
  Timer? _soon;
  bool _nowAfter = false;

  /// What is sent right after the upload under way: the app went to the background ([_again], the paper is read then), or
  /// the page was left ([_left], read while its inputs were still there).
  bool _again = false;
  ExamDraft? _left;

  /// Nothing is sent before the server's own copy was read ([release]): the first answer on a new device would replace
  /// what another one saved.
  bool _held;

  /// The server's draft as this device knows it: the last one it took, or that the paper was merged with.
  int? _known;
  Map<String, Answer>? _synced;

  /// Sent, and never heard whether it arrived ([ExamDraft.tried]).
  Map<String, List<ExamTry>> _tried = {};

  /// Times in a row the server held another device's draft instead of taking this one's.
  int _refusals = 0;
  static const _refusalsMax = 5;

  /// Goes up when the paper is another one, or gone: an answer to an upload of before no longer counts.
  int _paper = 0;

  bool get held => _held;
  int? get known => _known;
  Map<String, Answer> get synced => _synced ?? const {};
  Map<String, List<ExamTry>> get tried => _tried;

  /// The server's draft was asked for: from now on drafts are sent.
  void release() => _held = false;

  /// What was kept on this device about the server's draft.
  void restore(ExamDraft draft) {
    _known = draft.seq;
    _synced = draft.synced;
    _tried = {...draft.tried};
    _lastSeq = [
      _lastSeq,
      draft.seq ?? 0,
      for (final t in _tried.values)
        for (final x in t) x.seq,
    ].reduce(math.max);
  }

  /// The server's draft with [seq] and [answers] was read, and the paper is merged with it.
  void took(int seq, Map<String, Answer> answers) {
    _known = seq;
    _synced = answers;
    _tried = {};
    _lastSeq = math.max(_lastSeq, seq);
    _remoteDirty = false;
  }

  /// After [took]. [unsent]: the paper has something that draft has not, so it goes out at the next turn; not for ever,
  /// should the server always hold another one.
  void merged({required bool unsent}) {
    if (_disposed) return;
    _placeOnly = false;
    _remoteDirty = unsent && _refusals <= _refusalsMax;
    _writeSoon();
  }

  /// Another paper (a new run): nothing is known of the server's copy.
  void hold() {
    _held = true;
    _forget();
  }

  void _forget() {
    _paper++;
    _known = null;
    _synced = null;
    _tried = {};
    _refusals = 0;
    _remoteDirty = false;
    _left = null;
    _again = false;
  }

  /// Local writes go one after another, so a clear can never be overtaken by an older save.
  Future<void> _chain = Future<void>.value();

  /// The paper changed: save it after the typing pauses.
  void changed() {
    if (_disposed) return;
    _placeOnly = false;
    _remoteDirty = true;
    _refusals = 0;
    _writeSoon();
  }

  /// The page or a mark changed: kept on this device like an answer, but none, so the server gets nothing.
  void placeChanged() {
    if (!_disposed) _writeSoon();
  }

  void _writeSoon() {
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(debounce, () => unawaited(flush()));
  }

  /// Writes a pending change now; true when nothing is left unsaved (or it was saved), false when the write failed.
  Future<bool> flush() {
    _debounce?.cancel();
    _debounce = null;
    if (!_dirty) return _chain.then((_) => !status.value.failed);
    final now = snapshot();
    final draft = upload == null ? now : now?.at(_known, _synced, _tried);
    final placeOnly = _placeOnly;
    _dirty = false;
    _placeOnly = true;
    if (draft == null) return _chain.then((_) => true);
    final done = Completer<bool>();
    _chain = _chain.then((_) async {
      final ok = await store.save(userId, activityId, draft);
      if (!_disposed) {
        final now = ok && (!placeOnly || status.value.failed);
        status.value = DraftStatus(savedAt: now ? _clock() : status.value.savedAt, failed: !ok);
      }
      done.complete(ok);
    });
    return done.future;
  }

  /// Starts sending to the server while something changed (exams).
  void startUpload() {
    if (upload == null || _uploadTimer != null || _disposed) return;
    _uploadTimer = Timer(uploadEvery, _tick);
  }

  /// The next turn, counted from now (once uploads were started).
  void _armUpload() {
    if (_uploadTimer == null || _disposed) return;
    _uploadTimer?.cancel();
    _uploadTimer = Timer(_failures > 0 ? retryEvery : uploadEvery, _tick);
  }

  /// Another request of this page goes out now and can go along with an upload (the monitor's beat): the draft's turn is
  /// now, instead of at a time of its own. While uploads fail they keep to their pauses, and nothing else waits for them.
  void turn() {
    if (_failures > 0) return;
    _armUpload();
    syncRemote(force: true);
  }

  /// From the 2nd failure in a row on only every 2nd, 3rd … 5th tick (two minutes at most apart); the copy on the
  /// device is complete.
  void _tick() {
    _armUpload();
    if (_skip > 0) {
      _skip--;
      return;
    }
    syncRemote(force: true);
  }

  /// The connection is back, or the time is nearly over: the pauses after failures end and what is unsent goes out now, or
  /// after the upload under way; at most every [_nowEvery], however often the connection comes and goes.
  void syncNow() {
    if (_disposed || upload == null) return;
    _failures = _skip = 0;
    if (_uploading) {
      _nowAfter = true;
      return;
    }
    if (_soon != null) return;
    final last = _lastTryAt;
    final wait = last == null ? 0 : _nowEvery.inMilliseconds - (_clock() - last);
    if (wait <= 0) return syncRemote(force: true);
    // A clock set back must not hold it up.
    _soon = Timer(Duration(milliseconds: math.min(wait, _nowEvery.inMilliseconds)), () {
      _soon = null;
      syncRemote(force: true);
    });
  }

  /// Best effort, never awaited by the paper: sends the current draft if it changed since the last upload.
  /// Not within [uploadEvery] of the last one unless [force] is set (e.g. its own turn or moving to the background).
  void syncRemote({bool force = false}) => _send(force: force);

  /// [left]: the paper of a page that is gone, which is not read any more. It is written to this device only when it goes
  /// out as the page goes ([record]): later a page opened again may already have saved something newer there.
  void _send({required bool force, ExamDraft? left, bool record = false}) {
    final send = upload;
    if (send == null || (_disposed && left == null) || _held || _uploading || !_remoteDirty) return;
    final now = _clock();
    if (!force && _lastRemoteSentAt != null && now - _lastRemoteSentAt! < uploadEvery.inMilliseconds) return;
    final draft = (left ?? snapshot())?.at(_known, _synced, _tried);
    if (draft == null) return;
    _remoteDirty = false;
    _uploading = true;
    _armUpload();
    final prevSentAt = _lastRemoteSentAt;
    _lastRemoteSentAt = _lastTryAt = now;
    // Epoch milliseconds, and strictly increasing within this controller: stays ordered across app restarts too.
    final seq = _lastSeq = (now > _lastSeq ? now : _lastSeq + 1);
    final paper = _paper;
    // Written down before it goes: the answer to it can get lost, and the App can be killed before the next one.
    _tried = {
      for (final id in {...synced.keys, ..._tried.keys, ...draft.answers.keys})
        if (_triedWith(id, draft.answers[id], seq) case final tries when tries.isNotEmpty) id: tries,
    };
    // Only this one: an earlier one may still be what the server has.
    void notStored() => _tried = {
      for (final e in _tried.entries)
        if ([
              for (final t in e.value)
                if (t.seq != seq) t,
            ]
            case final tries when tries.isNotEmpty)
          e.key: tries,
    };
    void write() {
      if (_disposed) return;
      _dirty = true;
      unawaited(flush());
    }

    if (record) {
      final written = left!.at(_known, _synced, _tried);
      _chain = _chain.then((_) => store.save(userId, activityId, written));
    } else {
      write();
    }
    unawaited(
      send(draft, seq)
          .then((saved) {
            if (_failures > 0) {
              _failures = _skip = 0;
              _armUpload();
            }
            if (paper != _paper) return;
            if (saved == null) return notStored();
            if (saved.newer case final newer?) {
              notStored();
              _refusals++;
              _remoteDirty = true;
              // Another device's draft stands; the page that would merge it is gone.
              _left = null;
              if (!_disposed) onNewer?.call(newer);
              return;
            }
            _refusals = 0;
            if (saved.seq < (_known ?? 0)) return;
            _known = saved.seq;
            _lastSeq = math.max(_lastSeq, saved.seq);
            _synced = {
              for (final e in draft.answers.entries)
                if (!saved.rejected.contains(e.key)) e.key: e.value,
            };
            _tried = {};
            write();
          })
          .catchError((Object e) {
            _skip = math.min(_failures++, 4);
            _armUpload();
            if (paper != _paper) return;
            // Turned away: it is not there. Anything else may have arrived without its answer getting back.
            if (e is AppError && !e.isUnavailable && (e.status ?? 500) < 500) notStored();
            // The server copy is a bonus: try again at the next change without blocking cooldown.
            _remoteDirty = true;
            _lastRemoteSentAt = prevSentAt;
          })
          .whenComplete(() {
            _uploading = false;
            final left = _left, again = _again;
            _left = null;
            _again = false;
            if (left != null) return _sendLeft(left);
            if (again) return syncRemote(force: true);
            if (!_nowAfter) return;
            _nowAfter = false;
            syncNow();
          }),
    );
  }

  void _sendLeft(ExamDraft left, {bool record = false}) {
    if (mayUploadLeft?.call() ?? true) _send(force: true, left: left, record: record);
  }

  /// What was sent of a question without word, now that [answer] goes out with [seq].
  List<ExamTry> _triedWith(String id, Answer? answer, int seq) {
    final before = _tried[id] ?? const [];
    final mark = answerMark(answer);
    final isNew = before.isEmpty ? !sameAnswer(synced[id], answer) : before.last.mark != mark;
    return isNew ? [...before, (seq: seq, mark: mark)] : before;
  }

  /// The paper was handed in (or discarded): the draft and anything still waiting to be written go.
  Future<void> clear() {
    _debounce?.cancel();
    _debounce = null;
    _dirty = false;
    _placeOnly = true;
    _forget();
    final done = Completer<void>();
    _chain = _chain.then((_) async {
      await store.clear(userId, activityId);
      done.complete();
    });
    return done.future;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed || _disposed) return;
    // Going to the background can end the process: write and send what is there.
    unawaited(flush());
    if (_uploading) {
      // Not through [syncNow]: its pause is a timer, which may never fire in the background.
      _again = _remoteDirty;
    } else {
      syncRemote(force: true);
    }
  }

  /// Leaving the page: the pending change is read now (before the page's inputs are gone) and written locally.
  void dispose() {
    if (_disposed) return;
    // The last of it goes to the server too, for another device: no tick comes after this.
    final left = upload != null && _remoteDirty ? snapshot() : null;
    if (_dirty) unawaited(flush());
    _disposed = true;
    _debounce?.cancel();
    _uploadTimer?.cancel();
    _soon?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    // The notifier outlives this call by the last write only; nothing listens after the page is gone.
    status.dispose();
    if (left == null) return;
    if (_uploading) {
      _left = left;
    } else {
      // Once the frame that took the page is over: only then is it known whether the account or the App went with it.
      final paper = _paper;
      scheduleMicrotask(() {
        if (paper == _paper) _sendLeft(left, record: true);
      });
    }
  }
}
