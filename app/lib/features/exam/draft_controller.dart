import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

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
/// - with an [upload] (exams only) the draft also goes to the server every [uploadEvery] and on [syncRemote]
///   (a question change), best effort: a failure or a slow server changes nothing for the student.
///
/// Drafts are keyed by user id + activity id. [snapshot] reads the paper as it is *now* (null: nothing to save yet).
class DraftController with WidgetsBindingObserver {
  DraftController({
    required this.store,
    required this.userId,
    required this.activityId,
    required this.snapshot,
    this.upload,
    this.debounce = const Duration(milliseconds: 400),
    this.uploadEvery = const Duration(seconds: 24),
    int Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    WidgetsBinding.instance.addObserver(this);
  }

  final ExamDraftStore store;
  final String userId;
  final String activityId;
  final ExamDraft? Function() snapshot;

  /// Sends the draft to the server (exams); [seq] orders requests so a late one never replaces a newer draft.
  final Future<void> Function(ExamDraft draft, int seq)? upload;
  final Duration debounce;
  final Duration uploadEvery;
  final int Function() _clock;

  /// What the answer bar shows.
  final ValueNotifier<DraftStatus> status = ValueNotifier(const DraftStatus());

  Timer? _debounce;
  Timer? _uploadTimer;
  bool _dirty = false;
  bool _remoteDirty = false;
  bool _uploading = false;

  /// Failed uploads in a row, and how many ticks to leave out because of them.
  int _failures = 0;
  int _skip = 0;
  bool _disposed = false;
  int _lastSeq = 0;
  int? _lastRemoteSentAt;

  /// Local writes go one after another, so a clear can never be overtaken by an older save.
  Future<void> _chain = Future<void>.value();

  /// The paper changed: save it after the typing pauses.
  void changed() {
    if (_disposed) return;
    _dirty = true;
    _remoteDirty = true;
    _debounce?.cancel();
    _debounce = Timer(debounce, () => unawaited(flush()));
  }

  /// Writes a pending change now; true when nothing is left unsaved (or it was saved), false when the write failed.
  Future<bool> flush() {
    _debounce?.cancel();
    _debounce = null;
    if (!_dirty) return _chain.then((_) => !status.value.failed);
    final draft = snapshot();
    _dirty = false;
    if (draft == null) return _chain.then((_) => true);
    final done = Completer<bool>();
    _chain = _chain.then((_) async {
      final ok = await store.save(userId, activityId, draft);
      if (!_disposed) status.value = ok ? DraftStatus(savedAt: _clock()) : DraftStatus(savedAt: status.value.savedAt, failed: true);
      done.complete(ok);
    });
    return done.future;
  }

  /// Starts sending to the server every [uploadEvery] while something changed (exams).
  void startUpload() {
    if (upload == null || _uploadTimer != null || _disposed) return;
    _uploadTimer = Timer.periodic(uploadEvery, (_) => _tick());
  }

  /// From the 2nd failure in a row on only every 2nd, 3rd … 5th tick (two minutes at most apart); the copy on the
  /// device is complete.
  void _tick() {
    if (_skip > 0) {
      _skip--;
      return;
    }
    syncRemote(force: true);
  }

  /// Best effort, never awaited by the paper: sends the current draft if it changed since the last upload.
  /// Non-forced calls coalesce bursts within 5s unless [force] is set (e.g. periodic tick or moving to background).
  void syncRemote({bool force = false}) {
    final send = upload;
    if (send == null || _disposed || _uploading || !_remoteDirty) return;
    final now = _clock();
    if (!force && _lastRemoteSentAt != null && now - _lastRemoteSentAt! < 5000) return;
    final draft = snapshot();
    if (draft == null) return;
    _remoteDirty = false;
    _uploading = true;
    final prevSentAt = _lastRemoteSentAt;
    _lastRemoteSentAt = now;
    // Epoch milliseconds, and strictly increasing within this controller: stays ordered across app restarts too.
    final seq = _lastSeq = (now > _lastSeq ? now : _lastSeq + 1);
    unawaited(
      send(draft, seq)
          .then((_) => _failures = _skip = 0)
          .catchError((Object _) {
            _skip = math.min(_failures++, 4);
            // The server copy is a bonus: try again at the next change without blocking cooldown.
            _remoteDirty = true;
            _lastRemoteSentAt = prevSentAt;
            return 0;
          })
          .whenComplete(() => _uploading = false),
    );
  }

  /// The paper was handed in (or discarded): the draft and anything still waiting to be written go.
  Future<void> clear() {
    _debounce?.cancel();
    _debounce = null;
    _dirty = false;
    _remoteDirty = false;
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
    syncRemote(force: true);
  }

  /// Leaving the page: the pending change is read now (before the page's inputs are gone) and written locally.
  void dispose() {
    if (_disposed) return;
    // Only the local copy is written on the way out; the server copy has the periodic and background sends.
    if (_dirty) unawaited(flush());
    _disposed = true;
    _debounce?.cancel();
    _uploadTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    // The notifier outlives this call by the last write only; nothing listens after the page is gone.
    status.dispose();
  }
}
