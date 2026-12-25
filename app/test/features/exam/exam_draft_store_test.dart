import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/exam/exam_draft_store.dart';

ExamDraft draft({String user = 's1', int run = 1, Map<String, Answer>? answers, List<String>? items}) => ExamDraft(
  userId: user,
  runNo: run,
  savedAt: 5,
  items: items,
  answers: answers ?? {'i1': const Answer(text: '草稿')},
);

void main() {
  const store = ExamDraftStore();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('save then load round-trips answers, run and the paper', () async {
    expect(await store.save('s1', 'q1', draft(items: ['i1', 'i2'])), isTrue);
    final back = await store.load('s1', 'q1');
    expect(back?.userId, 's1');
    expect(back?.runNo, 1);
    expect(back?.items, ['i1', 'i2']);
    expect(back?.answers['i1']?.text, '草稿');
  });

  test('drafts are keyed by user and activity: two accounts on one device never meet', () async {
    await store.save('s1', 'q1', draft());
    await store.save(
      's2',
      'q1',
      draft(
        user: 's2',
        answers: {'i1': const Answer(text: '別人')},
      ),
    );
    expect((await store.load('s1', 'q1'))?.answers['i1']?.text, '草稿');
    expect((await store.load('s2', 'q1'))?.answers['i1']?.text, '別人');
    expect(await store.load('s1', 'q2'), isNull);
    expect(ExamDraftStore.keyOf('s1', 'q1'), isNot(ExamDraftStore.keyOf('s2', 'q1')));
  });

  test('a draft saved by an earlier version (keyed by activity only) is read for its own user, then moved', () async {
    SharedPreferences.setMockInitialValues({'uc_exam_draft_q1': jsonEncode(draft().toJson())});
    expect(await store.load('s2', 'q1'), isNull); // not this user's
    expect((await store.load('s1', 'q1'))?.answers['i1']?.text, '草稿');
    await store.save('s1', 'q1', draft());
    expect((await SharedPreferences.getInstance()).getString('uc_exam_draft_q1'), isNull);
  });

  test(
    'clear removes only that user\'s draft of that activity; clearForUser leaves other users alone; clearAll removes every draft',
    () async {
      await store.save('s1', 'q1', draft());
      await store.save('s2', 'q1', draft(user: 's2'));
      await store.clear('s1', 'q1');
      expect(await store.load('s1', 'q1'), isNull);
      expect(await store.load('s2', 'q1'), isNotNull);

      await store.save('s1', 'q1', draft());
      await store.clearForUser('s1');
      expect(await store.load('s1', 'q1'), isNull);
      expect(await store.load('s2', 'q1'), isNotNull);

      await store.clearAll();
      expect(await store.load('s2', 'q1'), isNull);
    },
  );

  test('marks and the page are kept; a draft without them, or with nonsense, loads with none and page 0', () async {
    await store.save('s1', 'q1', ExamDraft(userId: 's1', runNo: 1, answers: const {}, marks: const {'i2'}, page: 3));
    final back = await store.load('s1', 'q1');
    expect(back?.marks, {'i2'});
    expect(back?.page, 3);
    for (final j in [
      <String, dynamic>{},
      {'marks': 'x', 'page': -2},
      {
        'marks': [3],
        'page': 'x',
      },
    ]) {
      final d = ExamDraft.fromJson(j);
      expect(d.marks, isEmpty);
      expect(d.page, 0);
    }
  });

  test('unreadable storage loads as no draft', () async {
    SharedPreferences.setMockInitialValues({ExamDraftStore.keyOf('s1', 'q1'): 'not json'});
    expect(await store.load('s1', 'q1'), isNull);
  });

  test('answersFor keeps only items of the paper the server gives now (and the one it was written on)', () {
    final d = draft(
      answers: {
        'i1': const Answer(text: 'a'),
        'i2': const Answer(text: 'b'),
        'i3': const Answer(text: 'c'),
      },
      items: ['i1', 'i2'],
    );
    expect(d.answersFor(['i2', 'i3']).keys, ['i2']);
    expect(
      draft(
        answers: {
          'i1': const Answer(text: 'a'),
          'i3': const Answer(text: 'c'),
        },
      ).answersFor(['i1']).keys,
      ['i1'],
    );
  });
}
