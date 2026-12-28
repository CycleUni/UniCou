import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/exam/draft_controller.dart';
import 'package:unicou_app/features/exam/exam_draft_store.dart';

class _Store extends ExamDraftStore {
  _Store({this.ok = true});
  bool ok;
  final saved = <ExamDraft>[];
  int clears = 0;

  @override
  Future<bool> save(String userId, String activityId, ExamDraft draft) async {
    if (ok) saved.add(draft);
    return ok;
  }

  @override
  Future<void> clear(String userId, String activityId) async => clears++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var text = 'a';
  ExamDraft snap() => ExamDraft(
    userId: 's1',
    runNo: 1,
    answers: {'i1': Answer(text: text)},
  );

  setUp(() => text = 'a');

  DraftController make(_Store store, {Future<void> Function(ExamDraft, int)? upload, int Function()? clock}) => DraftController(
    store: store,
    userId: 's1',
    activityId: 'q1',
    snapshot: snap,
    clock: clock ?? () => 1000,
    upload: upload == null
        ? null
        : (d, seq) async {
            await upload(d, seq);
            return (seq: seq, rejected: const <String>{}, newer: null);
          },
  );

  testWidgets('a burst of keystrokes writes once, after the pause, with the latest text', (tester) async {
    final store = _Store();
    final c = make(store);
    for (final t in ['a', 'ab', 'abc']) {
      text = t;
      c.changed();
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(store.saved, isEmpty); // still typing
    await tester.pump(const Duration(milliseconds: 400));
    expect(store.saved.length, 1);
    expect(store.saved.single.answers['i1']?.text, 'abc');
    expect(c.status.value.savedAt, 1000);
    expect(c.status.value.failed, isFalse);
    c.dispose();
  });

  testWidgets('a place (page, marks) is written here only: never uploaded, and not said to be answers saved', (tester) async {
    final store = _Store();
    var uploads = 0;
    final c = make(store, upload: (_, _) async => uploads++)..startUpload();
    c.placeChanged();
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.saved, hasLength(1));
    expect(c.status.value.savedAt, isNull);
    c.syncRemote(force: true);
    await tester.pump(const Duration(seconds: 60));
    expect(uploads, 0);
    // With an answer waiting too, it is one write and it counts.
    c
      ..changed()
      ..placeChanged();
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.saved, hasLength(2));
    expect(c.status.value.savedAt, 1000);
    // Could not be written: said, whatever it was.
    store.ok = false;
    c.placeChanged();
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.status.value.failed, isTrue);
    c.dispose();
  });

  testWidgets('flush writes a pending change at once (before a hand-in)', (tester) async {
    final store = _Store();
    final c = make(store);
    text = 'now';
    c.changed();
    expect(await c.flush(), isTrue);
    expect(store.saved.single.answers['i1']?.text, 'now');
    await tester.pump(const Duration(seconds: 1));
    expect(store.saved.length, 1); // the debounce timer did not write it again
    c.dispose();
  });

  testWidgets('dispose writes what was pending and does not wait for the pause', (tester) async {
    final store = _Store();
    final c = make(store);
    text = 'leaving';
    c.changed();
    c.dispose();
    await tester.pump();
    expect(store.saved.single.answers['i1']?.text, 'leaving');
  });

  testWidgets('going to the background writes at once', (tester) async {
    final store = _Store();
    final c = make(store);
    text = 'bg';
    c.changed();
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump();
    expect(store.saved.single.answers['i1']?.text, 'bg');
    c.dispose();
  });

  testWidgets('a failed write is reported, not swallowed, and clears once a later write works', (tester) async {
    final store = _Store(ok: false);
    final c = make(store);
    c.changed();
    expect(await c.flush(), isFalse);
    expect(c.status.value.failed, isTrue);
    store.ok = true;
    c.changed();
    expect(await c.flush(), isTrue);
    expect(c.status.value.failed, isFalse);
    expect(c.status.value.savedAt, 1000);
    c.dispose();
  });

  testWidgets('clear drops the draft and a pending change is not written afterwards', (tester) async {
    final store = _Store();
    final c = make(store);
    c.changed();
    await c.clear();
    await tester.pump(const Duration(seconds: 1));
    expect(store.saved, isEmpty);
    expect(store.clears, 1);
    c.dispose();
  });

  testWidgets('the server copy goes out every interval while it changed, in order; a failure is tried again', (tester) async {
    final store = _Store();
    final sent = <(String, int)>[];
    var fail = true;
    var now = 5000;
    final c = make(
      store,
      clock: () => now,
      upload: (d, seq) async {
        sent.add((d.answers['i1']!.text!, seq));
        if (fail) throw StateError('offline');
      },
    )..startUpload();
    text = 'one';
    c.changed();
    await tester.pump(const Duration(seconds: 59));
    expect(sent, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, [('one', 5000)]);
    await tester.pump(const Duration(seconds: 24)); // failed: tried again sooner, with a newer seq
    expect(sent.last, ('one', 5001));
    fail = false;
    // Failed twice in a row: one interval is left out.
    await tester.pump(const Duration(seconds: 24));
    expect(sent.last, ('one', 5001));
    await tester.pump(const Duration(seconds: 24));
    expect(sent.last, ('one', 5002));
    final count = sent.length;
    await tester.pump(const Duration(seconds: 120)); // unchanged since: nothing more
    expect(sent.length, count);
    now = 8000;
    text = 'two';
    c.changed();
    c.syncRemote(); // less than an interval after the last one: left to the next turn
    await tester.pump();
    expect(sent.length, count);
    now = 65000;
    text = 'three';
    c.changed();
    c.syncRemote(); // an interval after it: sends at once
    await tester.pump();
    expect(sent.last, ('three', 65000));
    now = 66000;
    text = 'four';
    c.changed();
    c.didChangeAppLifecycleState(AppLifecycleState.paused); // backgrounding forces an immediate upload
    await tester.pump();
    expect(sent.last, ('four', 66000));
    c.dispose();
  });

  testWidgets('the next turn is counted from the last upload, whatever sent it', (tester) async {
    var now = 1000, n = 0;
    final c = make(_Store(), clock: () => now, upload: (_, _) async => n++)..startUpload();
    Future<void> pass(int seconds) {
      now += seconds * 1000;
      return tester.pump(Duration(seconds: seconds));
    }

    await pass(50);
    c
      ..changed()
      ..syncRemote();
    expect(n, 1);
    await pass(1);
    c.changed();
    await pass(58);
    expect(n, 1);
    await pass(1);
    expect(n, 2);
    c.dispose();
  });

  testWidgets('a turn with the monitor: sent then and not again by itself; none while uploads fail', (tester) async {
    var n = 0, fail = false;
    final c = make(
      _Store(),
      upload: (_, _) async {
        n++;
        if (fail) throw StateError('offline');
      },
    )..startUpload();
    await tester.pump(const Duration(seconds: 59));
    for (var minute = 1; minute <= 3; minute++) {
      c
        ..changed()
        ..turn();
      expect(n, minute);
      await tester.pump(const Duration(seconds: 1));
      c.changed();
      await tester.pump(const Duration(seconds: 58));
    }
    fail = true;
    c.turn();
    expect(n, 4);
    await tester.pump();
    c.turn();
    expect(n, 4);
    c.dispose();
  });

  testWidgets('failed uploads come less and less often, never closer than their interval, and do not end', (tester) async {
    var tries = 0;
    final c = make(_Store(), upload: (d, seq) async => throw StateError('${tries++}'));
    c.startUpload();
    c.changed();
    await tester.pump(c.uploadEvery);
    expect(tries, 1);
    final at = <int>[];
    for (var tick = 2; tick <= 25; tick++) {
      final before = tries;
      await tester.pump(c.retryEvery);
      if (tries > before) at.add(tick);
    }
    expect(at, [2, 4, 7, 11, 16, 21]);
    c.dispose();
  });

  testWidgets('stored with a higher seq than the one sent: the next one goes on from that and above it', (tester) async {
    final sent = <(int?, int)>[];
    final c = DraftController(
      store: _Store(),
      userId: 's1',
      activityId: 'q1',
      snapshot: snap,
      clock: () => 1000,
      upload: (d, seq) async {
        sent.add((d.seq, seq));
        return (seq: seq + 5000, rejected: const <String>{}, newer: null);
      },
    )..startUpload();
    c.changed();
    await tester.pump(c.uploadEvery);
    text = 'b';
    c.changed();
    await tester.pump(c.uploadEvery);
    expect(sent, [(null, 1000), (6000, 6001)]);
    c.dispose();
  });

  testWidgets('an upload for the paper before a new run says nothing about the new one', (tester) async {
    final gate = Completer<void>();
    final sent = <(int?, int)>[];
    final c = DraftController(
      store: _Store(),
      userId: 's1',
      activityId: 'q1',
      snapshot: snap,
      clock: () => 1000,
      upload: (d, seq) async {
        sent.add((d.seq, seq));
        if (sent.length == 1) await gate.future;
        return (seq: seq + 5000, rejected: const <String>{}, newer: null);
      },
    )..startUpload();
    c.changed();
    await tester.pump(c.uploadEvery);
    c
      ..hold()
      ..release();
    gate.complete();
    await tester.pump();
    expect(c.known, isNull);
    text = 'b';
    c.changed();
    await tester.pump(c.uploadEvery);
    await tester.pump(c.uploadEvery);
    expect(sent.last.$1, isNull);
    c.dispose();
  });

  testWidgets('stored, but a later draft was read meanwhile: that one stays what is known', (tester) async {
    final gate = Completer<void>();
    final c = make(_Store(), upload: (_, _) => gate.future)..startUpload();
    c.changed();
    await tester.pump(c.uploadEvery);
    c.took(9000, const {'i1': Answer(text: 'their')});
    gate.complete();
    await tester.pump();
    expect(c.known, 9000);
    expect(c.synced['i1']?.text, 'their');
    c.dispose();
  });

  for (final (status, code, kept) in [(422, 'common.errValidation', false), (503, 'common.errUnavailable', true)]) {
    testWidgets('an upload answered with $status ${kept ? 'may have arrived' : 'is not there'}', (tester) async {
      final c = make(
        _Store(),
        upload: (_, _) async => throw AppError(code: code, status: status),
      )..startUpload();
      c.changed();
      await tester.pump(c.uploadEvery);
      expect(c.tried.keys, kept ? ['i1'] : isEmpty);
      c.dispose();
    });
  }

  testWidgets('sync now during an upload: once more after it, though the pauses after failures had grown', (tester) async {
    final gate = Completer<void>();
    var n = 0;
    final c = make(
      _Store(),
      upload: (_, _) async {
        n++;
        if (n == 1) await gate.future;
      },
    )..startUpload();
    c.changed();
    await tester.pump(c.uploadEvery);
    text = 'b';
    c
      ..changed()
      ..syncNow();
    expect(n, 1);
    gate.complete();
    await tester.pump();
    expect(n, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(n, 2);
    c.dispose();
  });

  testWidgets('a draft with no upload never asks the server', (tester) async {
    final c = make(_Store())..startUpload();
    c.changed();
    c.syncRemote();
    await tester.pump(const Duration(seconds: 30));
    c.dispose();
  });

  testWidgets('leaving the page sends what is unsent once more, and nothing when all was sent or the paper is held', (tester) async {
    final sent = <String>[];
    final store = _Store();
    final c = make(store, upload: (d, _) async => sent.add(d.answers['i1']!.text!))..startUpload();
    text = 'last';
    c.changed();
    c.dispose();
    await tester.pump(const Duration(seconds: 60));
    expect(sent, ['last']);
    expect(store.saved.last.answers['i1']?.text, 'last');

    final again = make(store, upload: (d, _) async => sent.add(d.answers['i1']!.text!));
    again.changed();
    again.syncRemote(force: true);
    await tester.pump(const Duration(seconds: 1));
    again.dispose();
    final held = make(store, upload: (d, _) async => sent.add(d.answers['i1']!.text!))..hold();
    held.changed();
    held.dispose();
    await tester.pump();
    expect(sent, ['last', 'last']);
  });

  testWidgets('leaving while an upload is under way: what was typed since goes after it, read before the inputs go', (tester) async {
    final gate = Completer<void>();
    final sent = <(String, int?)>[];
    final store = _Store();
    final c = DraftController(
      store: store,
      userId: 's1',
      activityId: 'q1',
      snapshot: snap,
      clock: () => 1000,
      upload: (d, seq) async {
        sent.add((d.answers['i1']!.text!, d.seq));
        if (sent.length == 1) await gate.future;
        return (seq: seq, rejected: const <String>{}, newer: null);
      },
    )..startUpload();
    c.changed();
    await tester.pump(c.uploadEvery);
    text = 'b';
    c.changed();
    c.dispose();
    await tester.pump();
    final writes = store.saved.length;
    text = 'gone';
    gate.complete();
    await tester.pump(const Duration(seconds: 60));
    expect(sent, [('a', null), ('b', 1000)]);
    // A page opened again meanwhile may have saved something newer on the device.
    expect(store.saved.length, writes);
  });

  testWidgets('leaving during an upload, then handed in: nothing more is sent', (tester) async {
    final gate = Completer<void>();
    var n = 0;
    final c = make(
      _Store(),
      upload: (_, _) async {
        if (++n == 1) await gate.future;
      },
    )..startUpload();
    c.changed();
    await tester.pump(c.uploadEvery);
    c.changed();
    c.dispose();
    unawaited(c.clear());
    gate.complete();
    await tester.pump(const Duration(seconds: 60));
    expect(n, 1);
  });

  testWidgets('going to the background during an upload: what was typed since goes right after it', (tester) async {
    final gate = Completer<void>();
    final sent = <String>[];
    final c = make(
      _Store(),
      upload: (d, _) async {
        sent.add(d.answers['i1']!.text!);
        if (sent.length == 1) await gate.future;
      },
    )..startUpload();
    c.changed();
    await tester.pump(c.uploadEvery);
    text = 'b';
    c.changed();
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    gate.complete();
    await tester.pump();
    expect(sent, ['a', 'b']);
    c.dispose();
  });
}
