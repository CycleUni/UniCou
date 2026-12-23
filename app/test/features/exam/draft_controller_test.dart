import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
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

  DraftController make(_Store store, {Future<void> Function(ExamDraft, int)? upload, int Function()? clock}) =>
      DraftController(store: store, userId: 's1', activityId: 'q1', snapshot: snap, upload: upload, clock: clock ?? () => 1000);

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
    await tester.pump(const Duration(seconds: 24));
    expect(sent, [('one', 5000)]);
    await tester.pump(const Duration(seconds: 24)); // failed: tried again, with a newer seq
    expect(sent.last, ('one', 5001));
    fail = false;
    // Failed twice in a row: one interval is left out.
    await tester.pump(const Duration(seconds: 24));
    expect(sent.last, ('one', 5001));
    await tester.pump(const Duration(seconds: 24));
    expect(sent.last, ('one', 5002));
    final count = sent.length;
    await tester.pump(const Duration(seconds: 48)); // unchanged since: nothing more
    expect(sent.length, count);
    now = 8000;
    text = 'two';
    c.changed();
    c.syncRemote(); // within 5s cooldown: coalesced unless forced
    await tester.pump();
    expect(sent.length, count);
    now = 10000;
    text = 'three';
    c.changed();
    c.syncRemote(); // past 5s cooldown: sends at once
    await tester.pump();
    expect(sent.last, ('three', 10000));
    now = 11000;
    text = 'four';
    c.changed();
    c.didChangeAppLifecycleState(AppLifecycleState.paused); // backgrounding forces an immediate upload
    await tester.pump();
    expect(sent.last, ('four', 11000));
    c.dispose();
  });

  testWidgets('failed uploads come less and less often, never closer than the interval, and do not end', (tester) async {
    var tries = 0;
    final c = make(_Store(), upload: (d, seq) async => throw StateError('${tries++}'));
    c.startUpload();
    c.changed();
    final at = <int>[];
    for (var tick = 1; tick <= 25; tick++) {
      final before = tries;
      await tester.pump(c.uploadEvery);
      if (tries > before) at.add(tick);
    }
    expect(at, [1, 2, 4, 7, 11, 16, 21]);
    c.dispose();
  });

  testWidgets('a draft with no upload never asks the server', (tester) async {
    final c = make(_Store())..startUpload();
    c.changed();
    c.syncRemote();
    await tester.pump(const Duration(seconds: 30));
    c.dispose();
  });
}
